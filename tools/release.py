#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""澄影重构版：检查 + 打包（苹果、安卓同一份脚本，自动认是哪一端）。

用法（在工程根目录里运行）：
  python3 tools/release.py check                  只检查（静态检查、版本号、更新记录、文案是否已生成、滤镜表）
  python3 tools/release.py pack [--out 目录]      先检查，再打包成 zip（默认放在工程目录的上一层）
  python3 tools/release.py cross <另一端工程目录>   对照两端：滤镜表、多功能面板按钮（id 和顺序、可用 / 占位）必须一致
  python3 tools/release.py all <另一端工程目录>     check + cross + pack，一条龙（推 GitHub 前跑这个）

压缩包规矩（交接文档第 5 节）：压缩包的根目录就是工程根（.github/、project.yml 或 app/ …），外面不能再套一层文件夹——
套了一层会导致 GitHub 构建失败。脚本打完包会自己检查这一点。

退出码：有任何一项不通过 = 1。
"""
import hashlib, os, re, subprocess, sys, zipfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
IOS = os.path.exists(os.path.join(ROOT, "project.yml"))
ANDROID = os.path.exists(os.path.join(ROOT, "app", "build.gradle"))
PLATFORM = "ios" if IOS else "android"

problems = []

def ok(msg): print("  ✓ " + msg)
def bad(msg): print("  ✗ " + msg); problems.append(msg)
def head(t): print("\n== " + t)

def read(p):
    return open(os.path.join(ROOT, p) if not os.path.isabs(p) else p, encoding="utf-8").read()

def run(cmd, label):
    r = subprocess.run(cmd, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    out = (r.stdout or "").strip().splitlines()
    tail = out[-1] if out else ""
    if r.returncode == 0: ok(label + (("：" + tail) if tail else ""))
    else:
        bad(label + " 没通过")
        for l in out[-8:]: print("      " + l)

# ───────────────────────── 版本号 ─────────────────────────

def version_info():
    """返回 (版本名, 构建号文字, 备注)；读不到就 None"""
    if IOS:
        y = read("project.yml")
        mv = re.search(r'MARKETING_VERSION:\s*"?([\d.]+)', y); bv = re.search(r'CURRENT_PROJECT_VERSION:\s*"?(\d+)', y)
        a = read("Rebuild/Sources/AppSupport.swift")
        av = re.search(r'static let version = "([\d.]+)"', a); ab = re.search(r'static let build = "(\d+)"', a)
        return (mv and mv.group(1), bv and bv.group(1), av and av.group(1), ab and ab.group(1))
    g = read("app/build.gradle")
    vc = re.search(r"versionCode\s+(\d+)", g); vn = re.search(r"versionName\s+['\"]([\d.]+)['\"]", g)
    return (vn and vn.group(1), vc and vc.group(1), None, None)

def check_version():
    head("版本号")
    v = version_info()
    if IOS:
        mv, bv, av, ab = v
        if not (mv and bv and av and ab): bad("读不到版本号（project.yml / AppSupport.swift）"); return None
        if (mv, bv) == (av, ab): ok("project.yml 与 AppSupport.swift 一致：%s（build %s）" % (mv, bv))
        else: bad("project.yml（%s / %s）和 AppSupport.swift（%s / %s）不一致" % (mv, bv, av, ab))
        return mv
    vn, vc = v[0], v[1]
    if not (vn and vc): bad("读不到 versionName / versionCode"); return None
    p = [int(x) for x in vn.split(".")] + [0, 0, 0]
    want = p[0] * 100000 + p[1] * 100 + p[2]
    if int(vc) == want: ok("versionName %s ↔ versionCode %s" % (vn, vc))
    else: bad("versionCode %s 和版本名 %s 对不上（应该是 %d）" % (vc, vn, want))
    return vn

def check_notes(ver):
    head("更新说明 / 更新记录")
    if not ver: return
    c = read("CHANGES.md").lstrip()
    first = c.splitlines()[0] if c else ""
    if ver in first: ok("CHANGES.md 第一段是 " + ver)
    else: bad("CHANGES.md 第一行不是 %s：%s" % (ver, first[:60]))
    import json
    up = json.load(open(os.path.join(ROOT, "tools", "content_src", "updates_%s.json" % PLATFORM), encoding="utf-8"))
    if up and up[0]["v"] == ver: ok("更新记录（updates_%s.json）最新一条是 %s" % (PLATFORM, ver))
    else: bad("更新记录最新一条是 %s，不是 %s" % (up[0]["v"] if up else "空", ver))
    for f in ("STATUS.md", "PROGRESS.md"):
        t = read(f)
        if ver in t[:1500]: ok(f + " 开头有 " + ver)
        else: bad("%s 开头没提到 %s（每次交付都要更新）" % (f, ver))

def md5(p):
    return hashlib.md5(open(p, "rb").read()).hexdigest() if os.path.exists(p) else ""

def check_generated():
    head("生成文件是否最新")
    gen = os.path.join(ROOT, "tools", "gen_content.py")
    target = os.path.join(ROOT, "Rebuild", "Sources", "ContentData.swift") if IOS else os.path.join(ROOT, "app", "src", "main", "java", "com", "lucida", "camera", "ContentData.java")
    before = md5(target)
    r = subprocess.run([sys.executable, gen], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    if r.returncode != 0: bad("gen_content.py 运行失败"); return
    if md5(target) == before: ok("ContentData 与 content_src 一致")
    else: bad("ContentData 和 content_src 不一致：已重新生成，请再运行一次并确认改动")

# ───────────────────────── 静态检查 ─────────────────────────

def check_static():
    head("静态检查")
    if IOS:
        run([sys.executable, "tools/swift_lint.py", "Rebuild/Sources"], "swift_lint")
        run([sys.executable, "tools/swift_refs.py", "Rebuild/Sources"], "swift_refs")
        run([sys.executable, "tools/swift_undefined.py", "Rebuild/Sources"], "swift_undefined（调用的函数找不到）")
        files = []
        for d, _, fs in os.walk(os.path.join(ROOT, "Rebuild")):
            files += [os.path.relpath(os.path.join(d, f), ROOT) for f in fs if f.endswith(".swift")]
        run([sys.executable, "tools/swift_balance.py"] + sorted(files), "swift_balance（%d 个文件）" % len(files))
    else:
        run([sys.executable, "tools/java_refs.py", "app/src/main/java/com/lucida/camera"], "java_refs")
        run([sys.executable, "tools/java_arity.py", "app/src/main/java/com/lucida/camera"], "java_arity（参数个数）")
        run([sys.executable, "tools/java_collide.py", "app/src/main/java/com/lucida/camera"], "java_collide（和系统方法撞名）")
        run([sys.executable, "tools/java_shadow.py", "app/src/main/java/com/lucida/camera"], "java_shadow（匿名类遮蔽外层方法）")
        run([sys.executable, "tools/java_undefined.py", "app/src/main/java/com/lucida/camera"], "java_undefined（调用的方法找不到）")
        if os.path.exists(os.path.join(ROOT, "tools", "java_shadow_xy.py")):
            run([sys.executable, "tools/java_shadow_xy.py", "app/src/main/java/com/lucida/camera"], "java_shadow_xy（对方版：撞名 + 遮蔽）")
        if os.path.exists(os.path.join(ROOT, "tools", "stitch_selftest.py")):
            run([sys.executable, "tools/stitch_selftest.py"], "拼接引擎自测（需要 JDK，没有就跳过）")
    for rel in (".github/workflows/ios.yml" if IOS else ".github/workflows/android.yml",):
        if os.path.exists(os.path.join(ROOT, rel)): ok(rel + " 在")
        else: bad("缺少 " + rel + "（GitHub 不会自动打包）")

# ───────────────────────── 滤镜表 / 面板按钮（两端对照用） ─────────────────────────

def _nums(s):
    return [float(x) for x in re.findall(r"-?\d*\.?\d+", s)]

def parse_filters(root):
    """返回 [(sid, name, desc, [con sat hi sh tmp cl sp gr hal], tint, shd)]"""
    out = []
    jp = os.path.join(root, "app", "src", "main", "java", "com", "lucida", "camera", "FilterState.java")
    sp = os.path.join(root, "Rebuild", "Sources", "FilterData.swift")
    if os.path.exists(jp):
        s = open(jp, encoding="utf-8").read()
        for m in re.finditer(r'new Item\("(\w+)",\s*"([^"]*)",\s*"([^"]*)",\s*([^;]*?),\s*(Z|new float\[\]\{[^}]*\}),\s*(Z|new float\[\]\{[^}]*\})\)', s):
            k = [float(x.replace("f", "")) for x in [t.strip() for t in m.group(4).split(",")]]
            tint = [0.0, 0.0, 0.0] if m.group(5) == "Z" else _nums(m.group(5).split("{")[1])
            shd = [0.0, 0.0, 0.0] if m.group(6) == "Z" else _nums(m.group(6).split("{")[1])
            out.append((m.group(1), m.group(2), m.group(3), k, tint, shd))
    elif os.path.exists(sp):
        s = open(sp, encoding="utf-8").read()
        for m in re.finditer(r'FilterItem\("(\w+)",\s*"([^"]*)",\s*"([^"]*)"((?:,\s*\w+:\s*(?:-?[\d.]+|\[[^\]]*\]))*)\)', s):
            kv = dict((a, b) for a, b in re.findall(r'(\w+):\s*(-?[\d.]+|\[[^\]]*\])', m.group(4)))
            g = lambda n: float(kv.get(n, "0"))
            k = [g("con"), g("sat"), g("hi"), g("sh"), g("tmp"), g("cl"), g("sp"), g("gr"), g("hal")]
            tint = _nums(kv["tint"]) if "tint" in kv else [0.0, 0.0, 0.0]
            shd = _nums(kv["shd"]) if "shd" in kv else [0.0, 0.0, 0.0]
            out.append((m.group(1), m.group(2), m.group(3), k, tint, shd))
    return out

def parse_panel(root):
    """返回 [(id, 状态 enabled/soon)]，按注册表顺序"""
    jp = os.path.join(root, "app", "src", "main", "java", "com", "lucida", "camera", "PanelRegistry.java")
    sp = os.path.join(root, "Rebuild", "Sources", "PanelRegistry.swift")
    out = []
    if os.path.exists(jp):
        for m in re.finditer(r'new Item\("(\w+)",\s*"[^"]*",\s*PanelGlyph\.\w+,\s*ST_(\w+)', open(jp, encoding="utf-8").read()):
            out.append((m.group(1), m.group(2).lower()))
    elif os.path.exists(sp):
        for m in re.finditer(r'PanelItem\(id:\s*"(\w+)".*?state:\s*\.(\w+)', open(sp, encoding="utf-8").read()):
            out.append((m.group(1), "enabled" if m.group(2) == "enabled" else m.group(2)))
    return out

EXPECT_SIDS = ["none", "leicanat", "leicabw", "portra", "classic", "zeiss", "cine800"]

def check_filters_local():
    head("滤镜影调（本端）")
    f = parse_filters(ROOT)
    if [x[0] for x in f] == EXPECT_SIDS: ok("7 项，顺序：" + " / ".join(EXPECT_SIDS))
    else: bad("滤镜表读出来是 %s，应该是 %s" % ([x[0] for x in f], EXPECT_SIDS))

def cross(other):
    head("两端对照")
    other = os.path.abspath(other)
    if not os.path.isdir(other): bad("找不到另一端工程目录：" + other); return
    a, b = parse_filters(ROOT), parse_filters(other)
    if not a or not b: bad("有一端读不到滤镜表"); return
    if a == b: ok("滤镜表完全一致（%d 项：sid、名称、说明、全部数值、色偏）" % len(a))
    else:
        bad("两端滤镜表不一致")
        for x, y in zip(a, b):
            if x != y: print("      本端 %s\n      对端 %s" % (x, y))
        if len(a) != len(b): print("      数量不同：%d vs %d" % (len(a), len(b)))
    pa, pb = parse_panel(ROOT), parse_panel(other)
    if pa and pa == pb: ok("多功能面板按钮 id、顺序、可用 / 占位状态一致（%d 个）" % len(pa))
    else:
        bad("多功能面板按钮两端不一致")
        print("      本端 " + str(pa)); print("      对端 " + str(pb))
    sa, sb = _stitcher_paths(ROOT), _stitcher_paths(other)
    if sa and sb and os.path.splitext(sa)[1] != os.path.splitext(sb)[1]:
        ca, cb = _numeric_constants(sa), _numeric_constants(sb)
        if ca == cb: ok("两端拼接引擎的数值常量一致（%d 个）" % len(ca))
        else:
            bad("两端拼接引擎的数值常量不一致（改了一边忘了另一边？）")
            print("      只在 %s：%s" % (os.path.basename(sa), sorted(ca - cb))); print("      只在 %s：%s" % (os.path.basename(sb), sorted(cb - ca)))
    elif sa or sb:
        print("  · 提示：只有一端有全景拼接引擎，跳过拼接引擎比对")
    va, vb = _ver_of(ROOT), _ver_of(other)
    if va and va == vb: ok("两端版本名一致：" + va)
    else: print("  · 提示：两端版本名不同（%s vs %s）——只有一端有改动的版本这样是正常的" % (va, vb))

def _numeric_constants(path):
    """代码里出现的数值常量（去掉注释 / 字符串 / 0~4，统一成浮点数），用来比对 Java 与 Swift 两份拼接引擎是否改漏"""
    s = open(path, encoding="utf-8").read()
    s = re.sub(r"/\*.*?\*/", "", s, flags=re.S); s = re.sub(r"//[^\n]*", "", s); s = re.sub(r'"(?:\\.|[^"\\\n])*"', '""', s)
    out = set()
    for m in re.finditer(r"(?<![\w.])(\d*\.?\d+(?:[eE][-+]?\d+)?)[fFdD]?(?![\w])", s):
        try: v = float(m.group(1))
        except ValueError: continue
        if v in (0, 1, 2, 3, 4): continue
        out.add(round(v, 9))
    return out

def _stitcher_paths(root):
    j = os.path.join(root, "app", "src", "main", "java", "com", "lucida", "camera", "PanoStitcher.java")
    s = os.path.join(root, "Rebuild", "Sources", "PanoStitcher.swift")
    return j if os.path.exists(j) else (s if os.path.exists(s) else None)

def _ver_of(root):
    g = os.path.join(root, "app", "build.gradle"); y = os.path.join(root, "project.yml")
    if os.path.exists(g):
        m = re.search(r"versionName\s+['\"]([\d.]+)", open(g, encoding="utf-8").read()); return m and m.group(1)
    if os.path.exists(y):
        m = re.search(r'MARKETING_VERSION:\s*"?([\d.]+)', open(y, encoding="utf-8").read()); return m and m.group(1)

# ───────────────────────── 打包 ─────────────────────────

SKIP_DIRS = {".git", "build", ".gradle", ".idea", "__pycache__", "dist", "DerivedData", "xcuserdata", "Pods", ".swiftpm"}
SKIP_SUFFIX = (".xcodeproj", ".zip", ".ipa", ".apk", ".pyc")
SKIP_NAMES = {".DS_Store", "local.properties"}

def pack(out_dir=None, version=None):
    head("打包")
    ver = version or version_info()[0]
    name = ("LucidaRebuild-ios-%s.zip" if IOS else "lucida-rebuild-android-project-%s.zip") % ver
    out_dir = os.path.abspath(out_dir or os.path.join(ROOT, ".."))
    os.makedirs(out_dir, exist_ok=True)
    dest = os.path.join(out_dir, name)
    if os.path.exists(dest): os.remove(dest)
    n = 0
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as z:
        for d, dirs, fs in os.walk(ROOT):
            dirs[:] = sorted(x for x in dirs if x not in SKIP_DIRS and not x.endswith(SKIP_SUFFIX))
            for f in sorted(fs):
                if f in SKIP_NAMES or f.endswith(SKIP_SUFFIX): continue
                p = os.path.join(d, f); rel = os.path.relpath(p, ROOT).replace(os.sep, "/")
                z.write(p, rel); n += 1
    # 打完检查：根目录不能多套一层
    with zipfile.ZipFile(dest) as z:
        names = z.namelist()
        if z.testzip() is not None: bad("压缩包损坏")
        tops = {x.split("/")[0] for x in names}
        must = ["project.yml", ".github/workflows/ios.yml"] if IOS else ["app/build.gradle", ".github/workflows/android.yml"]
        if all(m in names for m in must): ok("根目录就是工程根（含 %s）" % "、".join(must))
        else: bad("压缩包根目录不对（缺 %s）；顶层是 %s" % ([m for m in must if m not in names], sorted(tops)[:6]))
        if len(tops) == 1 and "/" in names[0]: bad("外面套了一层文件夹：" + list(tops)[0])
    ok("%s（%d 个文件，%.1f MB）→ %s" % (name, n, os.path.getsize(dest) / 1048576.0, dest))
    return dest

def push_hint():
    head("推到 GitHub")
    print("  1. 解压后把内容放进仓库根目录（不要多套一层），然后：")
    print("       git add -A && git commit -m \"%s %s\" && git push" % (PLATFORM, version_info()[0]))
    print("  2. 推送后到仓库的 Actions 页看「%s」是否变绿，产物在该次运行的 Artifacts 里。" % ("澄影重构版 iOS 自动打包" if IOS else "澄影重构版 安卓自动打包"))
    print("  3. 只改 .md 文件的推送不会触发打包（工作流里 paths-ignore 了 **.md）。")

def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print(__doc__); return 0
    cmd = argv[1]
    out = None
    if "--out" in argv: out = argv[argv.index("--out") + 1]
    print("工程：%s（%s）" % (ROOT, "苹果" if IOS else "安卓" if ANDROID else "不认识"))
    if not (IOS or ANDROID): print("这里不是澄影工程根目录"); return 1
    def do_check():
        ver = check_version(); check_notes(ver); check_generated(); check_static(); check_filters_local(); return ver
    if cmd == "check": do_check()
    elif cmd == "cross":
        if len(argv) < 3: print("还需要另一端工程目录"); return 1
        cross(argv[2])
    elif cmd == "pack":
        ver = do_check()
        if problems: print("\n有问题，先不打包。"); return summary()
        pack(out, ver); push_hint()
    elif cmd == "all":
        if len(argv) < 3 or argv[2].startswith("--"): print("all 需要另一端工程目录"); return 1
        ver = do_check(); cross(argv[2])
        if problems: print("\n有问题，先不打包。"); return summary()
        pack(out, ver); push_hint()
    else: print("不认识的命令：" + cmd); return 1
    return summary()

def summary():
    print("\n" + ("全部通过。" if not problems else "共 %d 项没通过：" % len(problems)))
    for p in problems: print("  - " + p)
    return 0 if not problems else 1

if __name__ == "__main__":
    sys.exit(main(sys.argv))
