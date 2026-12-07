#!/usr/bin/env python3
"""安卓：查「方法名和系统基类方法撞名」——编译才会暴露、java_refs / java_arity 都查不出的一类错误。

典型例子（3.5.0 真实踩过）：Activity 子类里写 `private void setImmersive(boolean)`，而 android.app.Activity
本来就有 `public void setImmersive(boolean)`。同签名却把访问权限缩小 = javac 直接报错
「attempting to assign weaker access privileges」。改名后调用也要一起改，否则会悄悄命中系统方法。

做法：对工程里每个 Java 文件的每个方法声明，如果【不是 public】或【是 static】，而名字又出现在下面的「系统方法名表」里，
就列出来给人看（protected 覆写 onCreate / onDraw 这类合法的会标「合法覆写」）。
这是名字级别的粗查：没有 android.jar 也能跑；真正的最终裁判仍是 Gradle 编译。

用法（工程根目录）：python3 tools/java_collide.py app/src/main/java
退出码：有疑似撞名返回 1，否则 0。
"""
import re, sys, glob, os

NAMES = set("""setImmersive isImmersive setTitle getTitle finish recreate setContentView getWindow getIntent setIntent
setResult onBackPressed setTheme runOnUiThread startActivity findViewById setVisible isFinishing setProgress getProgress
setAlpha getAlpha setScaleX setScaleY setTag getTag setId getId setPadding setBackground setElevation setVisibility
getVisibility setEnabled isEnabled setSelected isSelected setActivated setPressed setClickable setFocusable setLayoutParams
invalidate requestLayout layout measure draw post postDelayed setText getText setTextColor setTextSize setTypeface setGravity
setChecked isChecked toggle setMax getMax setOrientation setForeground addView removeView getChildAt requestFocus clearFocus
bringToFront setX setY setZ getX getY setLeft setTop getContext getParent animate setRotation setPivotX setPivotY
setTranslationX setTranslationY toString equals hashCode onTouchEvent onDraw onMeasure onLayout onSizeChanged
dispatchTouchEvent dispatchDraw setRenderer requestRender onPause onResume getHolder setEGLContextClientVersion
setRenderMode setWillNotDraw performClick setOnClickListener setBackgroundColor getWidth getHeight getLeft getTop getRight
getBottom setScrollX setScrollY setContentDescription cancelLongPress computeScroll onCreate onDestroy onStart onStop
onRestart onNewIntent onActivityResult onRequestPermissionsResult onConfigurationChanged onWindowFocusChanged onKeyDown
onKeyUp getResources getSystemService getApplication getString getColor getDrawable""".split())
LEGAL_PROTECTED = {"onCreate", "onDestroy", "onStart", "onStop", "onRestart", "onPause", "onResume", "onDraw", "onMeasure",
                   "onLayout", "onSizeChanged", "onNewIntent", "onActivityResult", "onConfigurationChanged",
                   "dispatchDraw", "onAttachedToWindow", "onDetachedFromWindow"}

# 已人工确认不会撞名的（文件, 方法名）：写明原因，别随手往里加
ALLOW = {
    ("AppLog.java", "setEnabled"),          # 普通工具类，不继承任何系统类
    ("DualCameraActivity.java", "clearFocus"),  # Activity 本身没有 clearFocus（那是 View 的方法）
    ("DualLevelView.java", "setGravity"),   # 三个 float 参数，是重载，不是覆写
    ("GlassRefract.java", "draw"),          # 多参数，是重载
    ("GlassSdf.java", "draw"),              # 静态工具类
    ("WaveRenderer.java", "finish"),        # 渲染器内部类，不是 Activity
    ("PanoCaptureActivity.java", "setProgress"),  # 内部类 Overlay extends View：View 没有 setProgress，两个参数的重载也不会撞 Activity.setProgress(int)
}

_TOK = re.compile(r'''("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|//[^\n]*|/\*.*?\*/''', re.S)

def clean(s):
    """一次扫描同时处理字符串和注释：字符串里的 // 不是注释（先删注释会把后面一大段代码误吞）。"""
    return _TOK.sub(lambda m: '""' if m.group(1) else ' ', s)

def main(root):
    bad = 0
    for f in sorted(glob.glob(os.path.join(root, '**', '*.java'), recursive=True)):
        s = clean(open(f, encoding='utf-8').read())
        for m in re.finditer(r'^\s*((?:(?:public|private|protected|static|final|synchronized)\s+)*)([\w<>\[\],.?]+)\s+(\w+)\s*\(([^)]*)\)\s*(?:throws [\w, .]+)?\{', s, re.M):
            mods, ret, name, args = m.groups()
            if ret in ('return', 'new', 'else', 'if', 'while', 'for', 'switch') or name not in NAMES:
                continue
            if 'public' in mods and 'static' not in mods:
                continue
            if 'protected' in mods and 'static' not in mods and name in LEGAL_PROTECTED:
                continue
            if (os.path.basename(f), name) in ALLOW:
                continue
            bad += 1
            print(f"疑似撞名 {os.path.basename(f)}: {mods.strip() or '(包内)'} {ret} {name}({args.strip()[:40]})")
    if bad:
        print(f"\n共 {bad} 处。逐个确认：所在类是不是继承 Activity / View 等；是的话，改名，定义和所有调用一起改。")
    else:
        print("✓ 没有和系统基类方法撞名的声明")
    return 1 if bad else 0

if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else 'app/src/main/java'))
