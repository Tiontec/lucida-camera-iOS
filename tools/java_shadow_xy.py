#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Java 撞名 / 遮蔽检查（没有 android.jar 时用，补 java_refs / java_arity 查不到的两类编译错误）。

 一、匿名内部类遮蔽外层方法（3.6.0 构建失败的原因）
    在 new Runnable() { public void run() { … } } 这样的匿名类里，直接写 run(a, b, c)，
    Java 会先在匿名类自己身上找名字叫 run 的方法——找到了无参的 Runnable.run()，就不再往外层找，于是报「参数不匹配」。
    检查：匿名类里不带类名限定的调用 x(…)，如果 x 是这个匿名类型自己的方法，而且外层也有同名方法，参数个数还对不上 → 报错。
    修法：写成「外层类名.x(…)」，或者给外层方法改个别的名字。
 二、自己的方法和系统父类的方法同名（3.5.0 构建失败的原因）
    class PanoActivity extends Activity 里写 private void setImmersive(boolean)，和 Activity.setImmersive(boolean) 撞名：
    子类不能把父类的 public 方法改成 private，也不能用 static 去隐藏实例方法。
    检查：继承 Activity / View 一族的类里，声明了和系统方法同名同参数个数的方法：不是 public 或是 static → 报错；
    是 public 但没写 @Override → 提示（它会悄悄变成重写，多半不是你想要的）。

 已知的局限：系统类的方法清单是手工整理的常见项，不是全部；真正的编译才是最终裁判。
用法：python3 tools/java_shadow.py <java 源码目录>      退出码：有错误 = 1（提示不算）"""
import os, re, sys

# ───────────────────────── 系统方法清单（名字: 参数个数集合） ─────────────────────────
def _tbl(spec):
    out = {}
    for item in spec.split():
        name, _, ar = item.partition(":")
        out[name] = {int(x) for x in ar.split("|")} if ar else {0}
    return out

ACTIVITY = _tbl("""setImmersive:1 isImmersive isImmersive setProgress:1 setSecondaryProgress:1 setProgressBarVisibility:1 setProgressBarIndeterminate:1
 setProgressBarIndeterminateVisibility:1 setTitle:1 getTitle setTitleColor:1 getTitleColor setResult:1|2 finish:0|1 finishAffinity finishAndRemoveTask finishActivity:1
 recreate isFinishing isDestroyed isChangingConfigurations getWindow getWindowManager getIntent setIntent:1 getApplication getCallingActivity getCallingPackage
 setVisible:1 setTheme:1 getTheme setContentView:1|2 findViewById:1 requireViewById:1 getLayoutInflater getMenuInflater invalidateOptionsMenu openOptionsMenu closeOptionsMenu
 showDialog:1|2 dismissDialog:1 removeDialog:1 startActivity:1|2 startActivityForResult:2|3 startActivities:1|2 startIntentSender:5|6 requestPermissions:2 checkSelfPermission:1
 shouldShowRequestPermissionRationale:1 onBackPressed getActionBar setActionBar:1 setTaskDescription:1 setRequestedOrientation:1 getRequestedOrientation
 setFinishOnTouchOutside:1 setDefaultKeyMode:1 getCurrentFocus getFragmentManager getLoaderManager navigateUpTo:1 overridePendingTransition:2 postponeEnterTransition
 startPostponedEnterTransition enterPictureInPictureMode getLocalClassName getComponentName getTaskId isTaskRoot moveTaskToBack:1 reportFullyDrawn setShowWhenLocked:1
 setTurnScreenOn:1 startLockTask stopLockTask getParent isChild getString:1|2 getText:1 getResources getAssets getContentResolver getSystemService:1|2
 getSharedPreferences:2 getFilesDir getCacheDir getExternalFilesDir:1 getPackageName getPackageManager getApplicationContext getBaseContext getMainLooper getMainExecutor
 runOnUiThread:1 getVolumeControlStream setVolumeControlStream:1 getReferrer getDisplay isVoiceInteraction setPictureInPictureParams:1 isInMultiWindowMode
 isInPictureInPictureMode setRecentsScreenshotEnabled:1 getFragmentManager registerForContextMenu:1 unregisterForContextMenu:1 openContextMenu:1 closeContextMenu
 managedQuery:5 startManagingCursor:1 stopManagingCursor:1 setInheritShowWhenLocked:1 getMaxNumPictureInPictureActions getChangingConfigurations
 setPersistent:1 takeKeyEvents:1 hasWindowFocus startSearch:4 triggerSearch:2 getSearchEvent getActionBar sendBroadcast:1|2 registerReceiver:2|3|4 unregisterReceiver:1
 bindService:3 unbindService:1 startService:1 stopService:1 getColor:1 getDrawable:1 getClassLoader getSystemServiceName:1 getObbDir getDir:2 getDatabasePath:1""")

VIEW = _tbl("""invalidate:0|1|4 postInvalidate:0|4 post:1 postDelayed:2 postOnAnimation:1 postOnAnimationDelayed:2 removeCallbacks:1 requestLayout forceLayout
 getWidth getHeight getLeft getTop getRight getBottom setLeft:1 setTop:1 setRight:1 setBottom:1 setAlpha:1 getAlpha setVisibility:1 getVisibility setBackground:1
 setBackgroundColor:1 setBackgroundResource:1 setBackgroundDrawable:1 getBackground setPadding:4 getPaddingLeft getPaddingTop getPaddingRight getPaddingBottom
 setSelected:1 isSelected setEnabled:1 isEnabled setPressed:1 isPressed setClickable:1 isClickable setLongClickable:1 isLongClickable setFocusable:1 isFocusable
 isFocused requestFocus:0|1|2 clearFocus setTag:1|2 getTag:0|1 setId:1 getId setLayoutParams:1 getLayoutParams getParent getContext getResources getRootView
 setTranslationX:1 setTranslationY:1 setTranslationZ:1 getTranslationX getTranslationY getTranslationZ setScaleX:1 setScaleY:1 getScaleX getScaleY setRotation:1
 setRotationX:1 setRotationY:1 getRotation setPivotX:1 setPivotY:1 getPivotX getPivotY setX:1 setY:1 setZ:1 getX getY getZ setElevation:1 getElevation animate
 draw:1 onDraw:1 dispatchDraw:1 onMeasure:2 onLayout:5 layout:4 measure:2 setMinimumHeight:1 setMinimumWidth:1 getMinimumHeight getMinimumWidth isShown
 isAttachedToWindow setClipToOutline:1 setOutlineProvider:1 setForeground:1 getForeground setContentDescription:1 getContentDescription setScrollX:1 setScrollY:1
 getScrollX getScrollY scrollTo:2 scrollBy:2 getMeasuredWidth getMeasuredHeight setMeasuredDimension:2 resolveSize:2 setWillNotDraw:1 willNotDraw setLayerType:2
 getLayerType bringToFront setFocusableInTouchMode:1 setHovered:1 isHovered setSystemUiVisibility:1 getSystemUiVisibility onApplyWindowInsets:1 dispatchApplyWindowInsets:1
 requestApplyInsets setOnApplyWindowInsetsListener:1 setOnClickListener:1 setOnLongClickListener:1 setOnTouchListener:1 setOnFocusChangeListener:1 performClick
 performLongClick onTouchEvent:1 dispatchTouchEvent:1 onFinishInflate onAttachedToWindow onDetachedFromWindow onSizeChanged:4 onVisibilityChanged:2 onWindowFocusChanged:1
 setHasTransientState:1 getMatrix getAnimation setAnimation:1 clearAnimation startAnimation:1 setLabelFor:1 setTooltipText:1 setNextFocusDownId:1 setOverScrollMode:1
 getOverScrollMode setVerticalScrollBarEnabled:1 setHorizontalScrollBarEnabled:1 setScrollBarStyle:1 setSaveEnabled:1 setActivated:1 isActivated setKeepScreenOn:1
 getKeepScreenOn setLayoutDirection:1 getLayoutDirection setTextAlignment:1 getTextAlignment getDisplay getWindowToken getWindowVisibility getBaseline
 setBackgroundTintList:1 setForegroundGravity:1 getHandler getViewTreeObserver getLocationOnScreen:1 getLocationInWindow:1 getGlobalVisibleRect:1|2 getHitRect:1
 getDrawingRect:1 getFocusedRect:1 isLayoutRequested isOpaque getDrawingTime saveHierarchyState:1 restoreHierarchyState:1 setDrawingCacheEnabled:1 buildDrawingCache:0|1
 getDrawingCache:0|1 destroyDrawingCache onKeyDown:2 onKeyUp:2 setOnKeyListener:1 setOnDragListener:1 onDragEvent:1 startDrag:4 startDragAndDrop:4 setStateListAnimator:1
 getDefaultSize:2 combineMeasuredStates:2 generateViewId getVerticalFadingEdgeLength setFadingEdgeLength:1 onSetAlpha:1 hasOverlappingRendering""")
VIEWGROUP = dict(VIEW)
VIEWGROUP.update(_tbl("""addView:1|2|3|4 removeView:1 removeViewAt:1 removeAllViews removeViews:2 getChildCount getChildAt:1 indexOfChild:1 setClipChildren:1 setClipToPadding:1
 onInterceptTouchEvent:1 requestDisallowInterceptTouchEvent:1 drawChild:3 generateDefaultLayoutParams checkLayoutParams:1 findViewWithTag:1
 findViewById:1 setLayoutTransition:1 setLayoutAnimation:1 setDescendantFocusability:1 setMotionEventSplittingEnabled:1 bringChildToFront:1 setChildrenDrawingOrderEnabled:1
 addViewInLayout:4 attachViewToParent:3 detachViewFromParent:1 measureChild:3 measureChildren:2 measureChildWithMargins:5 setLayoutMode:1
 getClipChildren getClipToPadding getLayoutMode getFocusedChild setOnHierarchyChangeListener:1 setAddStatesFromChildren:1 dispatchSetPressed:1"""))
VIEWS_TEXT = dict(VIEWGROUP)
VIEWS_TEXT.update(_tbl("""setText:1|2|3|4 getText setTextColor:1 getCurrentTextColor setTextSize:1|2 setTypeface:1|2 getTypeface setGravity:1 getGravity setSingleLine:0|1 setMaxLines:1
 setMinLines:1 setLines:1 setEllipsize:1 setLineSpacing:2 setTextAlignment:1 setHint:1 setInputType:1 setImeOptions:1 append:1|3 setAllCaps:1 setTransformationMethod:1
 setCompoundDrawables:4 setCompoundDrawablePadding:1 setHighlightColor:1 setLinkTextColor:1 setMovementMethod:1 setOnEditorActionListener:1 setError:1|2 getLineCount
 setMarqueeRepeatLimit:1 setLetterSpacing:1 setShadowLayer:4 setTextScaleX:1 setPaintFlags:1 getPaint length setSelection:1|2 selectAll setSelectAllOnFocus:1
 setImageBitmap:1 setImageResource:1 setImageDrawable:1 setScaleType:1 setColorFilter:1|2 setImageMatrix:1 setAdjustViewBounds:1 setMaxWidth:1 setMaxHeight:1 getDrawable"""))

# 系统里本来就是 protected 的方法：子类写 protected 或 public 都合法，只有写成 private / 包可见 / static 才是错
PROTECTED = {"onDraw", "onMeasure", "onLayout", "onSizeChanged", "onAttachedToWindow", "onDetachedFromWindow", "onVisibilityChanged", "onFinishInflate",
             "dispatchDraw", "drawChild", "generateDefaultLayoutParams", "checkLayoutParams", "measureChild", "measureChildWithMargins", "onSetAlpha",
             "addViewInLayout", "attachViewToParent", "detachViewFromParent", "onDragEvent_"}

# 继承了这些类，就适用对应的清单
FAMILY = {
    "Activity": ACTIVITY, "FragmentActivity": ACTIVITY, "AppCompatActivity": ACTIVITY, "ListActivity": ACTIVITY,
    "View": VIEW, "SurfaceView": VIEW, "TextureView": VIEW, "GLSurfaceView": VIEW, "ProgressBar": VIEW, "ImageView": VIEWS_TEXT, "TextView": VIEWS_TEXT,
    "EditText": VIEWS_TEXT, "Button": VIEWS_TEXT, "CheckBox": VIEWS_TEXT, "Switch": VIEWS_TEXT,
    "ViewGroup": VIEWGROUP, "FrameLayout": VIEWGROUP, "LinearLayout": VIEWGROUP, "RelativeLayout": VIEWGROUP, "ScrollView": VIEWGROUP,
    "HorizontalScrollView": VIEWGROUP, "ConstraintLayout": VIEWGROUP, "RecyclerView": VIEWGROUP, "GridLayout": VIEWGROUP,
}

# 匿名类型自己的方法（名字: 参数个数集合）。项目里自己声明的接口 / 抽象类，会从源码里自动读出来
ANON = {
    "Runnable": _tbl("run:0"), "Thread": _tbl("run:0 start interrupt join:0|1 getName setName:1 isAlive isInterrupted getId"),
    "TimerTask": _tbl("run:0 cancel scheduledExecutionTime"), "Callable": _tbl("call:0"), "Comparator": _tbl("compare:2 equals:1 reversed"),
    "OnClickListener": _tbl("onClick:1|2"), "OnTouchListener": _tbl("onTouch:2"), "OnLongClickListener": _tbl("onLongClick:1"),
    "OnApplyWindowInsetsListener": _tbl("onApplyWindowInsets:2"), "ViewOutlineProvider": _tbl("getOutline:2"),
    "AnimatorListenerAdapter": _tbl("onAnimationStart:1|2 onAnimationEnd:1|2 onAnimationCancel:1 onAnimationRepeat:1 onAnimationPause:1 onAnimationResume:1"),
    "AnimatorUpdateListener": _tbl("onAnimationUpdate:1"), "OnImageAvailableListener": _tbl("onImageAvailable:1"),
    "SensorEventListener": _tbl("onSensorChanged:1 onAccuracyChanged:2"),
    "StateCallback": _tbl("onOpened:1 onDisconnected:1 onError:2 onClosed:1 onConfigured:1 onConfigureFailed:1 onReady:1 onActive:1 onSurfacePrepared:2"),
    "SurfaceTextureListener": _tbl("onSurfaceTextureAvailable:3 onSurfaceTextureSizeChanged:3 onSurfaceTextureDestroyed:1 onSurfaceTextureUpdated:1"),
    "Renderer": _tbl("onSurfaceCreated:2 onSurfaceChanged:3 onDrawFrame:1"), "Handler": _tbl("post:1 postDelayed:2 handleMessage:1 sendMessage:1 removeCallbacks:1"),
    "BroadcastReceiver": _tbl("onReceive:2"), "TextWatcher": _tbl("beforeTextChanged:4 onTextChanged:4 afterTextChanged:1"),
    "OnPixelCopyFinishedListener": _tbl("onPixelCopyFinished:1"), "OnCompletionListener": _tbl("onCompletion:1"),
}
for _v in ("View", "SurfaceView", "TextureView", "GLSurfaceView"): ANON[_v] = VIEW
for _v in ("FrameLayout", "LinearLayout", "RelativeLayout", "ScrollView", "ViewGroup", "HorizontalScrollView"): ANON[_v] = VIEWGROUP
for _v in ("TextView", "EditText", "ImageView", "Button"): ANON[_v] = VIEWS_TEXT

# ───────────────────────── 解析 ─────────────────────────
def strip(s):
    """去掉注释、字符串、字符常量里的内容（换成空格），保留换行和长度，行号不变"""
    out = []; i = 0; n = len(s)
    while i < n:
        c = s[i]
        if s.startswith("//", i):
            j = s.find("\n", i); j = n if j < 0 else j
            out.append(" " * (j - i)); i = j
        elif s.startswith("/*", i):
            j = s.find("*/", i + 2); j = n if j < 0 else j + 2
            out.append("".join(ch if ch == "\n" else " " for ch in s[i:j])); i = j
        elif c in "\"'":
            q = c; j = i + 1
            while j < n and s[j] != q:
                j += 2 if s[j] == "\\" else 1
            j = min(n, j + 1)
            out.append(q + " " * (j - i - 2) + q if j - i >= 2 else s[i:j]); i = j
        else:
            out.append(c); i += 1
    return "".join(out)

def match(s, i, o, c):
    d = 0
    for j in range(i, len(s)):
        if s[j] == o: d += 1
        elif s[j] == c:
            d -= 1
            if d == 0: return j
    return -1

def count_args(text):
    text = text.strip()
    if not text: return 0
    d = 0; a = 0; n = 1; prev = ""
    for i, ch in enumerate(text):
        if ch in "([{": d += 1
        elif ch in ")]}": d -= 1
        elif ch == "<" and prev and (prev.isalnum() or prev == "_") and i + 1 < len(text) and (text[i + 1].isupper() or text[i + 1] in "?>"): a += 1
        elif ch == ">" and a > 0 and prev != "-": a -= 1
        elif ch == "," and d == 0 and a == 0: n += 1
        if not ch.isspace(): prev = ch
    return n

METHOD_DECL = re.compile(r"((?:@\w+(?:\([^)]*\))?\s+)*)((?:(?:public|private|protected|static|final|abstract|synchronized|native|default)\s+)*)(?:<[^>]+>\s*)?([\w.<>\[\],? ]+?)\s+(\w+)\s*\(([^()]*)\)\s*(?:throws\s+[\w., ]+)?\s*[{;]")
NOT_METHOD = {"if", "for", "while", "switch", "catch", "return", "new", "else", "synchronized", "try", "throw", "do"}

def declared_methods(s):
    """[(名字, 参数个数, 修饰词集合, 带注解?, 行号)]"""
    out = []
    for m in METHOD_DECL.finditer(s):
        ret, name = m.group(3).strip(), m.group(4)
        toks = ret.split()
        if not toks or name in NOT_METHOD or toks[-1] in NOT_METHOD or ret in ("new", "return", "else"): continue
        mods = set(m.group(2).split()); ann = m.group(1) or ""
        out.append((name, count_args(m.group(5)), mods, "@Override" in ann, s.count("\n", 0, m.start(4)) + 1))
    return out

def main(root):
    srcs = {}
    for dp, _, fs in os.walk(root):
        for f in fs:
            if f.endswith(".java"):
                p = os.path.join(dp, f); srcs[p] = strip(open(p, encoding="utf-8").read())
    # 项目里自己声明的类型：名字 → 方法名与参数个数；继承关系
    proj_methods = {}; extends = {}
    for p, s in srcs.items():
        for m in re.finditer(r"\b(?:class|interface)\s+(\w+)(?:<[^>{]*>)?(?:\s+extends\s+([\w.<>, ]+?))?(?:\s+implements\s+[\w.<>, ]+?)?\s*\{", s):
            name = m.group(1); end = match(s, m.end() - 1, "{", "}")
            body = s[m.end():end] if end > 0 else ""
            d = proj_methods.setdefault(name, {})
            for (n, a, _mods, _ov, _ln) in declared_methods(body): d.setdefault(n, set()).add(a)
            if m.group(2): extends[name] = m.group(2).split(",")[0].split("<")[0].strip().split(".")[-1]
    def family(cls, seen=None):
        seen = seen or set()
        if cls in seen: return None
        seen.add(cls)
        sup = extends.get(cls)
        if sup is None: return None
        if sup in FAMILY: return FAMILY[sup]
        return family(sup, seen)

    errors, notes = [], []
    for p, s in srcs.items():
        rel = os.path.relpath(p, root)
        # 二：与系统父类方法同名
        for m in re.finditer(r"\bclass\s+(\w+)(?:<[^>{]*>)?\s+extends\s+([\w.]+)[^{]*\{", s):
            cls, sup = m.group(1), m.group(2).split(".")[-1]
            table = FAMILY.get(sup) or family(sup)
            if not table: continue
            end = match(s, m.end() - 1, "{", "}")
            body = s[m.end():end]
            base_line = s.count("\n", 0, m.end())
            # 只看这个类自己这一层的方法（跳过嵌套类 / 匿名类里的）
            depth_ok = []
            d = 0; start = 0
            flat = []
            for i, ch in enumerate(body):
                if ch == "{": d += 1
                elif ch == "}": d -= 1
                flat.append(ch if d == 0 or (d == 1 and ch in "{}") else (" " if ch != "\n" else "\n"))
            own = "".join(flat)
            for (n, a, mods, ov, ln) in declared_methods(own):
                if n in table and a in table[n]:
                    where = "%s:%d" % (rel, base_line + ln)
                    prot = n in PROTECTED
                    bad = ("static" in mods or "private" in mods or ("public" not in mods and "protected" not in mods)) if prot else ("static" in mods or "public" not in mods)
                    if bad:
                        errors.append("%s: %s 里的 %s(%d 个参数) 和系统 %s 的同名方法撞名，而且访问级别比系统的低（系统是 %s）或是 static → 编译错误「attempting to assign weaker access privileges / 不能隐藏」。改个别的名字。" % (where, cls, n, a, sup, "protected" if prot else "public"))
                    elif not ov:
                        notes.append("%s: %s 里的 %s(%d 个参数) 和系统 %s 的同名方法同名同参数，但没写 @Override——它会悄悄变成重写，确认是不是你想要的。" % (where, cls, n, sup))
        # 一：匿名类遮蔽外层方法
        file_methods = {}
        for (n, a, _m, _o, _l) in declared_methods(s): file_methods.setdefault(n, set()).add(a)
        anons = []
        for m in re.finditer(r"\bnew\s+([\w.]+)\s*(?:<[^>()]*>)?\s*\(", s):
            op = m.end() - 1; cp = match(s, op, "(", ")")
            if cp < 0: continue
            k = cp + 1
            while k < len(s) and s[k].isspace(): k += 1
            if k >= len(s) or s[k] != "{": continue
            end = match(s, k, "{", "}")
            if end < 0: continue
            typ = m.group(1).split(".")[-1]
            tbl = ANON.get(typ) or ({n: set(a) for n, a in proj_methods.get(typ, {}).items()} if typ in proj_methods else None)
            if not tbl: continue
            anons.append((k, end, typ, tbl))
        for m in re.finditer(r"(?<![\w.$])([a-z_]\w*)\s*\(", s):
            name = m.group(1); pos = m.start(1)
            if name in NOT_METHOD: continue
            before = s[max(0, pos - 40):pos].rstrip()
            if re.search(r"\bnew$", before): continue
            if before and (before[-1].isalnum() or before[-1] in "_>]") and not re.search(r"\b(return|else|throw|case|assert|yield)$", before): continue   # 方法声明，不是调用
            enclosing = [a for a in anons if a[0] < pos < a[1]]
            if not enclosing: continue
            inner = min(enclosing, key=lambda a: a[1] - a[0])                                   # 最里面那层匿名类
            k, end, typ, tbl = inner
            if name not in tbl: continue
            op = m.end() - 1; cp = match(s, op, "(", ")")
            nargs = count_args(s[op + 1:cp]) if cp > 0 else -1
            if nargs in tbl[name]: continue                                                      # 参数个数对得上：就是在调它自己的方法，没问题
            outer = set(file_methods.get(name, set())) - set(tbl[name])
            # 外层有同名方法（参数个数不同）才会被遮蔽
            if any(a == nargs for a in file_methods.get(name, set())):
                line = s.count("\n", 0, pos) + 1
                errors.append("%s:%d: 匿名 %s 里直接调用了 %s(%d 个参数)——匿名类自己有同名方法（%s 个参数），会先匹配它而不是外层的 %s，编译报「参数不匹配」。写成「类名.%s(…)」。"
                              % (rel, line, typ, name, nargs, "/".join(map(str, sorted(tbl[name]))), name, name))
    for n in notes: print("· 提示 " + n)
    if errors:
        for e in errors: print("✗ " + e)
        print("撞名 / 遮蔽检查：%d 个文件，%d 个错误" % (len(srcs), len(errors)))
        return 1
    print("撞名 / 遮蔽检查：%d 个文件，0 个错误%s" % (len(srcs), "，%d 条提示" % len(notes) if notes else ""))
    return 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
