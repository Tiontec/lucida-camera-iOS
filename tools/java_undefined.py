#!/usr/bin/env python3
"""安卓：查「调用还在、被调的方法没了」——合并最容易留下的编译错误（3.7.0 真实踩过）。

三方合并时，一边删 / 改名了某个方法，另一边的调用没跟着改，会得到：
    error: cannot find symbol  symbol: method playSplashWave(FrameLayout)
原来的 java_refs（查类引用）和 java_arity（查参数个数）都查不出这种「整个名字找不到」的情况。

做法：对每个未限定的方法调用 `foo(...)`（不含 `x.foo(...)`、`new Foo(...)`、方法声明本身），
名字必须满足其一：1) 工程里某处声明过；2) 在下面的「系统方法白名单」里（Activity / View / Context 等自带，
未限定调用它们是合法的）。都不满足就报。白名单是从「已经编译通过过的版本」里统计出来的，再补了一批常见的。
没有 android.jar 也能跑；是「名字找得到」的粗查，最终裁判仍是 Gradle 编译。
如果它误报了一个确实是系统方法的名字，把名字加进 FRAMEWORK 再重跑即可。

用法（工程根目录）：python3 tools/java_undefined.py app/src/main/java
退出码：有悬空调用返回 1，否则 0。
"""
import re, sys, glob, os

FRAMEWORK = set("""
addView animate checkSelfPermission getAlpha getBounds getContentResolver getDrawable getHeight getHolder getIntent getParent
getResources getSharedPreferences getSurfaceTexture getSystemService getVisibility getWidth getWindow indexOfChild invalidate
isAttachedToWindow isAvailable isEnabled isFinishing performClick post postDelayed postOnAnimation queueEvent removeCallbacks
removeView removeViewAt requestApplyInsets requestDisallowInterceptTouchEvent requestFocus requestPermissions requestRender
resolveSize setBackground setBackgroundColor setClickable setContentDescription setContentView setEGLConfigChooser
setEGLContextClientVersion setFocusable setFocusableInTouchMode setImageMatrix setLayoutParams setMeasuredDimension
setOnKeyListener setOpaque setOrientation setPadding setPreserveEGLContextOnPause setRenderMode setRenderer
setRequestedOrientation setResult setScaleType setScaleX setScaleY setSurfaceTextureListener setTransform setTranslationX
setTranslationY setVisibility setZOrderOnTop startActivity startActivityForResult startIntentSenderForResult
finish finishAffinity recreate runOnUiThread findViewById getApplicationContext getApplication getBaseContext getContext getString
getColor getAssets getPackageName getPackageManager getCacheDir getFilesDir getExternalFilesDir getMainLooper getLayoutInflater
getRequestedOrientation getCurrentFocus getTaskId getWindowManager isDestroyed isChangingConfigurations setIntent setTitle setTheme
setVisible onBackPressed overridePendingTransition sendBroadcast registerReceiver unregisterReceiver
performHapticFeedback playSoundEffect setHapticFeedbackEnabled isHapticFeedbackEnabled getHandler getDrawingRect getHitRect getGlobalVisibleRect getLocationOnScreen getLocationInWindow getLeft getTop getRight getBottom getX getY getZ setX setY setZ setAlpha setRotation setPivotX setPivotY setTag getTag setId getId
setEnabled setSelected isSelected setActivated setPressed isPressed requestLayout postInvalidate bringToFront clearAnimation
startAnimation setWillNotDraw setLayerType setClipToOutline setOutlineProvider invalidateOutline setElevation setForeground
getMeasuredWidth getMeasuredHeight getChildCount getChildAt removeAllViews getLayoutParams getPaddingLeft getPaddingTop
getPaddingRight getPaddingBottom setMinimumWidth setMinimumHeight setOnClickListener setOnTouchListener setOnLongClickListener
setSystemUiVisibility setFitsSystemWindows hasFocus clearFocus isShown getRootView getViewTreeObserver getTranslationX
getTranslationY getScaleX getScaleY getRotation getPivotX getPivotY setLeft setTop setRight setBottom
getText setText setTextColor setTextSize setTypeface setGravity setSingleLine setMaxLines setEllipsize setHint setImageBitmap
setImageResource setImageDrawable setColorFilter setChecked isChecked toggle setProgress getProgress setMax getMax
getHolder setZOrderMediaOverlay getSurface onSurfaceCreated onSurfaceChanged onDrawFrame
toString equals hashCode getClass wait notify notifyAll
""".split())

_TOK = re.compile(r'''("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|//[^\n]*|/\*.*?\*/''', re.S)
def clean(s):
    return _TOK.sub(lambda m: '""' if m.group(1) else '\n' * m.group(0).count('\n'), s)

KW = {'if', 'for', 'while', 'switch', 'catch', 'synchronized', 'return', 'new', 'super', 'this', 'else', 'throw', 'assert',
      'case', 'do', 'try', 'finally', 'instanceof', 'void', 'int', 'float', 'double', 'long', 'boolean', 'byte', 'char', 'short'}
DECL = re.compile(r'(?:^|[;{}\s>\)])(?:(?:public|private|protected|static|final|synchronized|abstract|native|default)\s+)*'
                  r'(?:<[^>]*>\s*)?[\w<>\[\],.?]+\s+(\w+)\s*\([^;{)]*\)\s*(?:throws [\w, .]+)?\s*[{;]')

def main(root):
    files = sorted(glob.glob(os.path.join(root, '**', '*.java'), recursive=True))
    declared = set(); calls = []
    for f in files:
        s = clean(open(f, encoding='utf-8').read())
        for m in DECL.finditer(s): declared.add(m.group(1))
        for m in re.finditer(r'(?<![\w.$])(\w+)\s*\(', s):
            n = m.group(1)
            if n in KW or n[0].isupper(): continue
            pre = s[max(0, m.start() - 30):m.start()]
            if re.search(r'\bnew\s+$', pre): continue
            if re.search(r'[\w>\]]\s+$', pre) and not re.search(r'\b(return|throw|else|case)\s+$', pre): continue
            calls.append((n, os.path.basename(f), s[:m.start()].count('\n') + 1))
    seen = set(); bad = 0
    for n, f, line in calls:
        if n in declared or n in FRAMEWORK or (n, f) in seen: continue
        seen.add((n, f)); bad += 1
        print(f"悬空调用：{f}:{line} 调用了 {n}(...)，但工程里没有声明这个方法，也不在系统方法白名单里。"
              f"（合并时被删 / 改名了？补回方法，或改调用）")
    if bad: print(f"\n共 {bad} 处。")
    else: print("✓ 所有未限定的方法调用都找得到声明")
    return 1 if bad else 0

if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else 'app/src/main/java'))
