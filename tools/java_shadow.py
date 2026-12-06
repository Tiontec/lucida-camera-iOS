#!/usr/bin/env python3
"""安卓：查「匿名类 / 内部类遮蔽外层同名方法」——编译才暴露的另一类错误（3.6.0 真实踩过）。

规则（Java 语言规定）：在匿名类里写不带限定的方法调用 `foo(...)`，编译器先在这个匿名类自己的成员里找名字叫 foo 的方法，
一旦这个类（含它继承 / 实现的接口，比如 Runnable 自带 `run()`）有同名方法，就只在它里面找，不再往外层找；
参数个数对不上就直接报错「method run in class <anonymous Runnable> cannot be applied to given types」。
典型：匿名 Runnable 里调用外层带参数的 `run(a, b, c)`。修法：写类名限定 `ZoomSheetAnim.run(...)`，或把外层方法改名。

做法：找出每个匿名类（`new X(...) { ... }`）和实现了常见接口的内部类，收集它自己声明的方法 + 它实现的接口 / 父类的已知方法，
再看类体里（不含更深一层的匿名类）有没有「未限定的调用，名字在这些成员里、参数个数却对不上」。
没有 android.jar 也能跑，是名字 + 参数个数级别的检查；最终裁判仍是 Gradle 编译。

用法（工程根目录）：python3 tools/java_shadow.py app/src/main/java
退出码：发现问题返回 1，否则 0。
"""
import re, sys, glob, os

# 常见父类 / 接口自带的方法：名字 -> 允许的参数个数集合
KNOWN = {
    "Runnable": {"run": {0}},
    "Callable": {"call": {0}},
    "Thread": {"run": {0}, "start": {0}, "interrupt": {0}, "join": {0, 1}, "isAlive": {0}, "getName": {0}, "setName": {1}},
    "TimerTask": {"run": {0}, "cancel": {0}},
    "Handler": {"handleMessage": {1}, "post": {1}, "postDelayed": {2}, "dispatchMessage": {1}, "sendMessage": {1}},
    "OnClickListener": {"onClick": {1}}, "OnLongClickListener": {"onLongClick": {1}}, "OnTouchListener": {"onTouch": {2}},
    "OnKeyListener": {"onKey": {3}}, "OnCheckedChangeListener": {"onCheckedChanged": {2}},
    "AnimatorListener": {"onAnimationStart": {1, 2}, "onAnimationEnd": {1, 2}, "onAnimationCancel": {1}, "onAnimationRepeat": {1}},
    "AnimatorListenerAdapter": {"onAnimationStart": {1, 2}, "onAnimationEnd": {1, 2}, "onAnimationCancel": {1}, "onAnimationRepeat": {1}, "onAnimationPause": {1}, "onAnimationResume": {1}},
    "AnimatorUpdateListener": {"onAnimationUpdate": {1}},
    "OnPreDrawListener": {"onPreDraw": {0}}, "OnGlobalLayoutListener": {"onGlobalLayout": {0}},
    "Comparator": {"compare": {2}, "reversed": {0}},
    "TextWatcher": {"beforeTextChanged": {4}, "onTextChanged": {4}, "afterTextChanged": {1}},
    "Callback": {"surfaceCreated": {1}, "surfaceChanged": {4}, "surfaceDestroyed": {1}},
    "Renderer": {"onSurfaceCreated": {2}, "onSurfaceChanged": {3}, "onDrawFrame": {1}},
    "SurfaceTextureListener": {"onSurfaceTextureAvailable": {3}, "onSurfaceTextureSizeChanged": {3}, "onSurfaceTextureDestroyed": {1}, "onSurfaceTextureUpdated": {1}},
}
OBJECT = {"toString": {0}, "equals": {1}, "hashCode": {0}, "getClass": {0}, "notify": {0}, "notifyAll": {0}, "wait": {0, 1, 2}, "clone": {0}, "finalize": {0}}
KEYWORDS = {"if", "for", "while", "switch", "catch", "synchronized", "return", "new", "super", "this", "else", "throw"}

_TOK = re.compile(r'''("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|//[^\n]*|/\*.*?\*/''', re.S)
def clean(s):
    # 字符串换成 ""；注释换成同样数量的换行（这样报出的行号和源文件一致）
    return _TOK.sub(lambda m: '""' if m.group(1) else '\n' * m.group(0).count('\n'), s)

def match(s, i, open_c, close_c):
    """s[i] == open_c，返回配对的 close_c 位置（找不到返回 -1）。"""
    d = 0
    for k in range(i, len(s)):
        c = s[k]
        if c == open_c: d += 1
        elif c == close_c:
            d -= 1
            if d == 0: return k
    return -1

def arity(args):
    args = args.strip()
    if not args: return 0
    d = 0; n = 1
    for c in args:
        if c in '([{<': d += 1
        elif c in ')]}>': d -= 1
        elif c == ',' and d == 0: n += 1
    return n

def decl_arities(params):
    """方法声明的参数个数集合；可变参数（String... x）接受 n-1 到很多个。"""
    n = arity(params)
    if '...' in params:
        return set(range(max(0, n - 1), 40))
    return {n}

def project_interfaces(files):
    """工程里自己声明的接口：名字 -> {方法: {参数个数}}（匿名实现它们时同样会遮蔽外层方法）。"""
    out = {}
    for f in files:
        s = clean(open(f, encoding='utf-8').read())
        for m in re.finditer(r'\binterface\s+(\w+)[^{]*\{', s):
            e = match(s, m.end() - 1, '{', '}')
            if e < 0: continue
            body = s[m.end():e]
            meths = {}
            for mm in re.finditer(r'(?:^|[;{}\s])[\w<>\[\],.?]+\s+(\w+)\s*\(([^)]*)\)\s*;', body):
                meths.setdefault(mm.group(1), set()).update(decl_arities(mm.group(2)))
            out[m.group(1)] = meths
    return out

def declared_methods(body):
    """类体第一层声明的方法：名字 -> {参数个数}。"""
    meths = {}; depth = 0; i = 0; out = []
    # 把更深层（大括号 >= 2）抹掉，只留第一层
    for c in body:
        if c == '{': depth += 1; out.append(' ' if depth > 1 else c)
        elif c == '}': out.append(' ' if depth > 1 else c); depth -= 1
        else: out.append(' ' if depth > 1 else c)
    top = ''.join(out)
    for mm in re.finditer(r'(?:public|private|protected|static|final|synchronized|\s)\s*[\w<>\[\],.?]+\s+(\w+)\s*\(([^)]*)\)\s*(?:throws [\w, .]+)?\{', top):
        if mm.group(1) in KEYWORDS: continue
        meths.setdefault(mm.group(1), set()).update(decl_arities(mm.group(2)))
    return meths

def blank_nested(body):
    """把更深一层的匿名类体抹成空格（它们单独检查，免得重复报或误报）。"""
    chars = list(body)
    for m in re.finditer(r'\bnew\s+[\w.<>]+\s*\(', body):
        p = match(body, m.end() - 1, '(', ')')
        if p < 0: continue
        q = p + 1
        while q < len(body) and body[q].isspace(): q += 1
        if q < len(body) and body[q] == '{':
            e = match(body, q, '{', '}')
            if e > 0:
                for k in range(q + 1, e): chars[k] = ' ' if chars[k] != '\n' else '\n'
    return ''.join(chars)

def check_body(f, text, base_line_off, supers, iface_map, report):
    avail = {}
    for k, v in OBJECT.items(): avail.setdefault(k, set()).update(v)
    for sname in supers:
        tbl = KNOWN.get(sname) or iface_map.get(sname) or {}
        for k, v in tbl.items(): avail.setdefault(k, set()).update(v)
    for k, v in declared_methods(text).items(): avail.setdefault(k, set()).update(v)
    own = blank_nested(text)
    for m in re.finditer(r'(?<![\w.$])(\w+)\s*\(', own):
        name = m.group(1)
        if name in KEYWORDS or name not in avail: continue
        # 跳过方法声明本身（前面是返回类型）
        pre = own[max(0, m.start() - 40):m.start()]
        if re.search(r'[\w>\]]\s+$', pre) and not re.search(r'\b(return|new|throw|else)\s+$', pre): continue
        e = match(own, m.end() - 1, '(', ')')
        if e < 0: continue
        n = arity(own[m.end():e])
        if n not in avail[name]:
            line = base_line_off + own[:m.start()].count('\n') + 1
            report.append((f, line, name, n, sorted(avail[name])))

def main(root):
    files = sorted(glob.glob(os.path.join(root, '**', '*.java'), recursive=True))
    ifaces = project_interfaces(files)
    report = []
    for f in files:
        s = clean(open(f, encoding='utf-8').read())
        # 匿名类
        for m in re.finditer(r'\bnew\s+([\w.<>]+)\s*\(', s):
            p = match(s, m.end() - 1, '(', ')')
            if p < 0: continue
            q = p + 1
            while q < len(s) and s[q].isspace(): q += 1
            if q >= len(s) or s[q] != '{': continue
            e = match(s, q, '{', '}')
            if e < 0: continue
            sup = m.group(1).split('.')[-1].split('<')[0]
            check_body(f, s[q + 1:e], s[:q + 1].count('\n'), [sup], ifaces, report)
        # 实现了常见接口 / 继承了常见类的具名类
        for m in re.finditer(r'\bclass\s+\w+(?:\s+extends\s+([\w.<>]+))?(?:\s+implements\s+([\w.<>, ]+))?\s*\{', s):
            sups = []
            if m.group(1): sups.append(m.group(1).split('.')[-1].split('<')[0])
            if m.group(2): sups += [x.strip().split('.')[-1].split('<')[0] for x in m.group(2).split(',')]
            sups = [x for x in sups if x in KNOWN or x in ifaces]
            if not sups: continue
            e = match(s, m.end() - 1, '{', '}')
            if e < 0: continue
            check_body(f, s[m.end():e], s[:m.end()].count('\n'), sups, ifaces, report)
    seen = set()
    for f, line, name, n, ok in report:
        key = (f, line, name)
        if key in seen: continue
        seen.add(key)
        print(f"遮蔽：{os.path.basename(f)}:{line} 调用 {name}({n} 个参数)——所在匿名类 / 内部类自己有同名方法（参数个数 {ok}），外层的同名方法被遮蔽。写类名限定或把外层方法改名。")
    if seen: print(f"\n共 {len(seen)} 处。")
    else: print("✓ 没有匿名类 / 内部类遮蔽外层同名方法的调用")
    return 1 if seen else 0

if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else 'app/src/main/java'))
