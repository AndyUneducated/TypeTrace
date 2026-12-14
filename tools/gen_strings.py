#!/usr/bin/env python3
"""Generates App/Resources/Localizable.xcstrings from the table below and
reports UI strings in App/ that have no Chinese translation yet.
Usage: python3 tools/gen_strings.py [--check]"""
import json, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
ZH = {
    # Navigation
    "Today": "今天", "Trends": "趋势", "Workload": "工作量", "Apps": "应用", "Keyboard": "键盘",
    "Content": "内容", "Reports": "报告", "Settings": "设置", 
    # Menu bar
    "Open TypeTrace": "打开字迹", "Quit": "退出", "Input Monitoring is off": "输入监控未开启",
    # Today
    "characters": "字", "vs yesterday": "较昨天", "Net output": "净产出", "Typing time": "打字时长",
    "Speed (chars/min)": "速度（字/分钟）", "Corrections": "纠错", "First – last key": "首次 – 末次按键",
    "Through the day": "全天分布", "Last 7 days": "最近 7 天", "Chinese": "中文", "Other": "其他",
    "Nothing typed yet today": "今天还没有打字", "No apps yet": "暂无应用",
    "estimated from key presses": "为按键估算",
    "Characters TypeTrace could not read from the screen are estimated from the keys you pressed.":
        "字迹无法从屏幕读取的字符，会根据你的按键估算。",
    # Banners
    "Data cannot be saved": "数据无法保存",
    "TypeTrace could not open its database, so nothing is being kept.": "字迹无法打开数据库，当前不会保存任何数据。",
    "Allow Input Monitoring": "允许输入监控",
    "TypeTrace needs this to count key presses. Turn it on for TypeTrace in System Settings; no keys are sent anywhere.":
        "字迹需要此权限来统计按键。请在系统设置中为字迹开启；按键不会发送到任何地方。",
    "Open Settings": "打开设置",
    "Allow Accessibility for exact counts": "允许辅助功能以获得精确字数",
    "With Accessibility, TypeTrace reads what actually reached the screen, so Chinese characters are counted exactly. Without it, counts are estimates.":
        "开启辅助功能后，字迹会读取真正上屏的内容，汉字数才是精确的；否则字数只能估算。",
    "Allow": "允许", "Use estimates": "使用估算",
    "Recording is paused": "记录已暂停", "Nothing is being counted until you resume.": "恢复之前不会统计任何内容。",
    "Resume": "恢复", "Paused by a password field": "因密码框暂停",
    "macOS hides typing from every app while a password field is active. Counting resumes on its own.":
        "密码框处于活动状态时，macOS 会对所有应用隐藏输入。统计会自动恢复。",
    # Settings
    "General": "通用", "Launch at login": "登录时启动", "Start counting as soon as you log in.": "登录后立即开始统计。",
    "Language": "语言", "Follows macOS unless you choose otherwise.": "默认跟随 macOS，也可手动选择。",
    "System": "跟随系统", "Pause recording": "暂停记录", "Stop counting until you turn this off.": "关闭此项之前停止统计。",
    "Capture": "采集", "Exact counts (Accessibility)": "精确字数（辅助功能）",
    "Read what reached the screen instead of estimating from key presses.": "读取真正上屏的内容，而不是根据按键估算。",
    "Record typed text": "记录打字原文",
    "Keep the text you type, encrypted on this Mac. Off by default; pasted text and passwords are never kept.":
        "把你打的字加密保存在这台 Mac 上。默认关闭；粘贴的内容和密码永不保存。",
    "Exact counts in Chrome-based browsers": "在 Chrome 内核浏览器中精确统计",
    "Asks Chromium apps to expose their text. May slightly change how their windows behave.":
        "请求 Chromium 应用公开其文本。可能轻微改变其窗口行为。",
    "Permissions": "权限", "Input Monitoring": "输入监控", "Accessibility": "辅助功能", "Granted": "已授权",
    "Capture diagnostics": "采集诊断",
    "Which layer is in effect for each app you typed in since launch.": "启动以来你打过字的每个应用，当前使用的是哪一层采集。",
    "Type somewhere to see it here.": "在任意应用中打字后会显示在这里。",
    "Exact": "精确", "Estimate · terminal": "估算 · 终端", "Estimate · app exposes no focus": "估算 · 应用未公开焦点",
    "Estimate · not a text field": "估算 · 不是文本框", "Estimate · document too large": "估算 · 文档过大",
    "Estimate · text not readable": "估算 · 文本不可读", "Not recorded · password field": "不记录 · 密码框",
    # Range bar and analysis pages
    "Day": "日", "Week": "周", "Month": "月", "Year": "年", "Now": "回到现在", "Earlier": "更早", "Later": "更晚",
    "vs previous period": "较上一周期", "No typing in this period": "这段时间没有打字",
    "Not enough typing yet": "打字数据还不够", "Click a bar to look closer": "点击柱子查看更细的时间",
    "Output": "产出", "Mix": "构成", "Editing": "编辑操作", "In perspective": "换个角度看", "Past year": "过去一年",
    "Kept": "留存率", "Per active day": "日均（有打字的日子）", "Best day": "最高的一天", "Key presses": "按键次数",
    "Letters": "字母", "Digits & symbols": "数字与符号", "Input methods": "输入法",
    "Pastes": "粘贴", "Copies": "复制", "Cuts": "剪切", "Undos": "撤销", "Pasted characters": "粘贴的字数",
    "A4 pages": "A4 页数", "Of a 200,000-character book": "相当于一本 20 万字的书的",
    "More than this share of your days": "超过了你这么多的日子", "Less": "少", "More": "多",
    "of active typing": "实际打字", "First key": "首次按键", "Last key": "末次按键",
    "Usual first key": "通常开始时间", "Usual last key": "通常结束时间", "Sessions": "打字段落",
    "Longest session": "最长一段", "Breaks": "休息次数", "Outside work hours": "工作时间以外",
    "When you type": "什么时候打字", "What you work on": "工作内容分布", "Focus": "专注度",
    "By session length": "按段落长度", "Work hours": "工作时间", "Weekends": "周末",
    "In sessions of 5+ minutes": "来自 5 分钟以上的段落", "Sessions per typing hour": "每打字小时的段落数",
    "Average break": "平均休息", "Longest break": "最长休息",
    "A session is a run of typing in one app with no pause over 30 seconds.": "一个段落指在同一个应用里连续打字、停顿不超过 30 秒。",
    "Minutes": "分钟", "minutes": "分钟", "Speed": "速度", "Corrected": "纠错率",
    "Code": "写代码", "Writing": "文档写作", "Chat & mail": "聊天与邮件", "Browser": "浏览器",
    "App": "应用", "Category": "分类", "Characters": "字数",
    "Categories are guessed from the app; choose another from the menu and TypeTrace remembers it.":
        "分类根据应用自动猜测；可以在菜单里改选，字迹会记住。",
    "How often each key is pressed": "每个键按下的次数", "How often a key is followed by Backspace": "每个键之后紧跟退格的比例",
    "Presses": "按键次数", "Most pressed": "按得最多", "Most corrected": "最常被纠正",
    "Keys are shown by position on a standard layout. Modifier keys are not recorded.": "按键按标准键盘布局的位置显示。修饰键不记录。",
    "Speed and corrections through the day": "全天的速度与纠错", "Corrections per 1,000 keys": "每千次按键的纠错数",
    "Working day": "工作日时段",
    "Typing outside these hours is shown as after-hours on the Workload page.": "这个时段以外的打字，会在工作量页显示为工作时间以外。",
    # Content and data
    "show the text you typed": "显示你打过的字", "Your typed text is locked": "打字原文已锁定",
    "Text is stored encrypted on this Mac and only shown after you confirm it is you.": "原文加密保存在这台 Mac 上，确认是你本人后才会显示。",
    "Unlock": "解锁", "Text recording is off": "未开启原文记录",
    "TypeTrace only counts characters. Turn on “Record typed text” in Settings to keep what you type, encrypted on this Mac.":
        "字迹目前只统计字数。在设置中开启“记录打字原文”后，才会把你打的字加密保存在这台 Mac 上。",
    "Unlock earlier text": "解锁之前的原文", "No text recorded on this day": "这一天没有记录原文", "No matches": "没有匹配的内容",
    "Search all text": "搜索全部原文", "Lock": "锁定", "Most typed": "最常打的词", "Most deleted": "最常删掉的内容",
    "Your data": "你的数据", "Keep typed text for": "原文保留时间",
    "Older text is deleted automatically. Counts are always kept.": "更早的原文会自动删除。统计数字始终保留。",
    "30 days": "30 天", "90 days": "90 天", "1 year": "1 年", "Forever": "永久",
    "Full backup": "完整备份",
    "One encrypted file with everything, including text. Use it to move to another Mac; importing merges and never duplicates.":
        "一个加密文件，包含全部数据和原文。可用来迁移到另一台 Mac；导入会合并，不会重复计数。",
    "Export…": "导出…", "Import…": "导入…", "Spreadsheet export": "导出表格",
    "Counts per minute as CSV. Never contains text.": "按分钟的统计数字，CSV 格式。不含任何原文。",
    "Export CSV…": "导出 CSV…", "Erase": "清除",
    "Erasing cannot be undone, and erased text is not restored by later imports.": "清除无法撤销，之后导入备份也不会恢复已清除的原文。",
    "Erase text…": "清除原文…", "Erase everything…": "清除全部数据…",
    "Nothing leaves this Mac unless you export it. TypeTrace contains no networking code.": "除非你主动导出，数据不会离开这台 Mac。字迹不含任何网络代码。",
    "Erase all typed text?": "清除全部打字原文？", "Erase text": "清除原文",
    "Counts stay. The text itself is deleted for good.": "统计数字保留，原文将被永久删除。",
    "Erase everything?": "清除全部数据？", "Erase everything": "清除全部数据",
    "All counts, sessions and text are deleted from this Mac. Importing a backup later can bring counts back, but never erased text.": "所有统计、段落和原文都会从这台 Mac 上删除。之后导入备份可以恢复统计数字，但已清除的原文不会恢复。",
    "The text key could not be read from the Keychain, so the backup was not made.": "无法从钥匙串读取原文密钥，备份未生成。",
    "This backup contains invalid data and was not imported.": "这份备份包含无效数据，未导入。",
    "This backup is too large to open.": "这份备份过大，无法打开。",
    "Text segments skipped": "跳过的原文段落",
    "Protect this backup": "为备份设置密码", "Open backup": "打开备份",
    "Choose a password. Without it the backup cannot be opened, and it cannot be recovered.": "请设置一个密码。没有它就无法打开备份，密码也无法找回。",
    "Enter the password this backup was exported with.": "请输入导出这份备份时设置的密码。",
    "Password": "密码", "Repeat password": "再次输入密码", "Cancel": "取消", "Export": "导出", "Import": "导入",
    "Imported": "已导入记录", "Text segments": "原文段落",
    "The password is wrong, or the file is damaged.": "密码错误，或文件已损坏。",
    "This is not a TypeTrace backup file.": "这不是字迹的备份文件。",
    "This backup was made by a newer version of TypeTrace.": "这份备份由更新版本的字迹创建。",
    "Enter a password.": "请输入密码。",
    # Reports
    "Summary": "摘要", "Year in review": "年度回顾", "Calendar": "日历",
    "Weekly report": "周报", "Monthly report": "月报", "Active days": "有打字的天数",
    "Busiest day": "最忙的一天", "Busiest hour": "最忙的时段", "Most used app": "最常用的应用",
    "Chinese share": "中文占比", "Longest run of active days": "最长连续打字天数",
    "Save image…": "保存图片…", "The image contains numbers only, never text you typed.": "图片只包含数字，不含任何打字原文。",
    "The image could not be created.": "无法生成图片。", "Click a day to open it in Trends.": "点击某一天，在趋势页中查看。",
    "characters typed this year": "今年打的字", "Books' worth": "相当于几本书", "Longest streak": "最长连续天数",
    "Month by month": "逐月", "Top apps": "最常用的应用",
}

# String literals that are not user-facing text.
IGNORE = re.compile(r"^(AppleSelectedInputSources$|Bundle ID$|Input Mode$|InputSourceKind$|Keyboard Input Method$|Keyboard Layout$|KeyboardLayout Name$|TypeTrace/|.$|Korean$|Kotoeri$|Squirrel$|TCIM$|TypeTrace content key$|TypeTrace: |%|[a-z0-9_.\-/:]+$|x-apple|TypeTrace$|AX|English$|简体中文$|[A-Z][a-zA-Z]+\.[a-zA-Z.\-]+$)")
CHART_LABELS = {"Hour", "Kind", "Average", "Share", "Value", "Key", "Rate", "Count", "Time", "Length", "Date", "Series"}

def used_strings():
    found = set()
    for path in (ROOT / "App").rglob("*.swift"):
        code = "\n".join(l for l in path.read_text().splitlines() if not l.strip().startswith("//"))
        for m in re.finditer(r'"((?:[^"\\\n]|\\.)*)"', code):
            text = m.group(1)
            if "\\(" in text or not text.strip() or IGNORE.match(text) or text in CHART_LABELS:
                continue
            if re.search(r"[A-Za-z]", text) and (text[0].isupper() or " " in text):
                found.add(text)
    return found

def main():
    missing = sorted(used_strings() - set(ZH))
    for text in missing:
        print("untranslated:", text)
    if "--check" in sys.argv:
        sys.exit(1 if missing else 0)
    strings = {en: {"localizations": {"zh-Hans": {"stringUnit": {"state": "translated", "value": zh}}}}
               for en, zh in sorted(ZH.items())}
    out = ROOT / "App/Resources/Localizable.xcstrings"
    out.write_text(json.dumps({"sourceLanguage": "en", "strings": strings, "version": "1.0"},
                              ensure_ascii=False, indent=2) + "\n")
    print(f"wrote {len(strings)} strings")

main()
