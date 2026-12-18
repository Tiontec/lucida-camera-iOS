#!/usr/bin/env python3
"""苹果：查「调用还在、被调的函数没了」——合并最容易留下的编译错误（3.7.0 安卓真实踩过，苹果的 swift_refs / swift_lint 查不出）。

三方合并时，一边删 / 改名了某个函数，另一边的调用没跟着改，编译会报：error: cannot find 'xxx' in scope。

做法：找出每个「未限定」的小写函数调用 `foo(...)`（不含 `x.foo(...)`、`Foo(...)` 初始化、函数声明本身）。
这个名字满足任意一条就放过：1) 工程里某处声明过（func / let / var / case / 参数 / 闭包参数 / for 变量）；
2) 在工程里以「不带括号」的形式出现过（说明它是变量 / 闭包 / 属性，调用的是闭包）；3) 在下面的白名单里（系统全局函数、继承自 UIKit 的方法）。
否则就是悬空调用，报出来。白名单是从「已经编译通过过的版本」统计出来的，再补了一批常见的。
没有 Xcode 也能跑；是「名字找得到」的粗查，最终裁判仍是 Xcode 编译。误报时把名字加进 FRAMEWORK 再重跑。

用法（工程根目录）：python3 tools/swift_undefined.py Rebuild/Sources
退出码：有悬空调用返回 1，否则 0。
"""
import re, sys, glob, os

FRAMEWORK = set("""
abs addChild addGestureRecognizer addSubview addTarget asin atan2 atan2f cbrt ceil compiler mach_task_basic_info mach_msg_type_number_t task_info task_flavor_t compression_encode_buffer compression_decode_buffer convert cos cosf
dismiss exp fatalError floor hypot insertSubview invalidateIntrinsicContentSize log log2f os_proc_available_memory simd_length simd_slerp pow powf
present presentingViewController sendActions sendSubviewToBack setImage setNeedsDisplay setNeedsLayout setTitleColor sin sinf
tan tanf tanh uname unsafeBitCast usleep utsname withAnimation
min max print round sqrt trunc lround stride zip dump debugPrint swap type autoreleasepool assert precondition preconditionFailure
assertionFailure canImport swift os numericCast withExtendedLifetime withUnsafeBytes withUnsafeMutableBytes withUnsafePointer
withUnsafeMutablePointer repeatElement sequence readLine exit atan acos tanh sinh cosh fmod modf remainder lgamma log10 exp2
becomeFirstResponder resignFirstResponder layoutIfNeeded setNeedsUpdateConstraints bringSubviewToFront removeFromSuperview
viewDidLoad viewWillAppear viewDidAppear viewWillDisappear viewDidDisappear viewDidLayoutSubviews viewWillLayoutSubviews
layoutSubviews draw touchesBegan touchesMoved touchesEnded touchesCancelled setNeedsStatusBarAppearanceUpdate
setNeedsUpdateOfHomeIndicatorAutoHidden performSegue show showDetailViewController addChildViewController
""".split())

def clean(s):
    # strip comments and string contents (keep newlines); Swift strings may contain \( ) interpolations -> blank them whole
    out=[];i=0;n=len(s)
    while i<n:
        c=s[i]
        if s.startswith('//',i):
            j=s.find('\n',i); j=n if j<0 else j; i=j; continue
        if s.startswith('/*',i):
            j=s.find('*/',i+2); j=n if j<0 else j+2
            out.append('\n'*s[i:j].count('\n')); i=j; continue
        if s.startswith('"""',i):
            j=s.find('"""',i+3); j=n if j<0 else j+3
            out.append('""'+'\n'*s[i:j].count('\n')); i=j; continue
        if c=='"':
            j=i+1; depth=0
            while j<n:
                if s[j]=='\\' and j+1<n and s[j+1]=='(' : depth+=1; j+=2; continue
                if s[j]=='\\': j+=2; continue
                if depth>0:
                    if s[j]=='(': depth+=1
                    elif s[j]==')': depth-=1
                    j+=1; continue
                if s[j]=='"': j+=1; break
                if s[j]=='\n': break
                j+=1
            out.append('""'); i=j; continue
        out.append(c); i+=1
    return ''.join(out)
KW={'if','for','while','switch','guard','return','catch','case','else','in','is','as','try','throw','defer','repeat','init','deinit','subscript','self','super','let','var','func','class','struct','enum','extension','protocol','where','get','set','willSet','didSet','do','await','async','some','any','inout','static','private','public','internal','fileprivate','open','final','override','convenience','required','lazy','weak','unowned','mutating','nonmutating','typealias','associatedtype','import','operator','precedencegroup','default','break','continue','fallthrough','nil','true','false','Self','Any','AnyObject','Type','Protocol'}
def analyse(root):
    files=sorted(glob.glob(os.path.join(root,'**','*.swift'),recursive=True))
    texts={f:clean(open(f,encoding='utf-8').read()) for f in files}
    alltext='\n'.join(texts.values())
    declared=set(re.findall(r'\bfunc\s+(\w+)',alltext))
    declared|=set(re.findall(r'\b(?:let|var|case)\s+(\w+)',alltext))
    declared|=set(re.findall(r'\bcase\s+(?:\w+\s*,\s*)*(\w+)',alltext))
    # parameter names / closure params / tuple labels / for-in vars
    declared|=set(re.findall(r'(?<![\w.])(\w+)\s*:\s*[\[\(@\w&]',alltext))
    declared|=set(re.findall(r'\b(?:_\s+)(\w+)\s*:',alltext))
    declared|=set(re.findall(r'\bfor\s+(\w+)',alltext))
    for m in re.finditer(r'\{\s*(?:\[[^\]]*\]\s*)?([\w,\s_]+?)\s*(?::[^}]*?)?\s+in\b',alltext):
        declared|=set(re.findall(r'\w+',m.group(1)))
    bare=set()   # identifiers that appear anywhere NOT followed by '('  (variables, closures, params, enum cases...)
    for m in re.finditer(r'(?<![\w.])(\w+)\b(?!\s*\()',alltext): bare.add(m.group(1))
    calls={}
    for f,t in texts.items():
        for m in re.finditer(r'(?<![\w.$#@])([a-z_]\w*)\s*\(',t):
            n=m.group(1)
            if n in KW: continue
            pre=t[max(0,m.start()-12):m.start()]
            if re.search(r'\bfunc\s+$',pre): continue
            calls.setdefault(n,[]).append((os.path.basename(f),t[:m.start()].count('\n')+1))
    return declared,bare,calls

def main(root):
    d, b, c = analyse(root)
    bad = 0
    for n in sorted(c):
        if n in d or n in b or n in FRAMEWORK: continue
        f, line = c[n][0]
        bad += 1
        print(f"悬空调用：{f}:{line} 调用了 {n}(...)，但工程里没有声明这个函数，也不在系统函数白名单里。（合并时被删 / 改名了？补回函数，或改调用）")
    if bad: print(f"\n共 {bad} 处。")
    else: print("✓ 所有未限定的函数调用都找得到声明")
    return 1 if bad else 0

if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else 'Rebuild/Sources'))
