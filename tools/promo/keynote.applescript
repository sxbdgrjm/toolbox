-- Toolbox promo Keynote deck (template; paths substituted by build_keynote.sh)
-- 7 页 = 7 个关键帧，溶解转场，30s 自动放映，含演讲备注。

set promoDir to "__PROMO__"
set keyPath to "__KEY_TMP__"
set moviePath to "__MOVIE_TMP__"
set pathsList to {promoDir & "/still-01.8.jpg", promoDir & "/still-05.2.jpg", promoDir & "/still-09.5.jpg", promoDir & "/still-14.2.jpg", promoDir & "/still-18.8.jpg", promoDir & "/still-23.2.jpg", promoDir & "/still-28.2.jpg"}
set notesList to {"Toolbox：macOS 桌面悬浮工具箱。⌘⇧Space 随时唤起。", "一个快捷键，面板从桌面浮现；可拖动、可缩放、可收起成窗口徽标。", "六个模块：文本模板、快速启动、计算器、计时器、闹钟、AI 助手。", "计时器：秒表 + 倒计时；面板收起也继续走，到点弹窗提醒。", "闹钟：定时/倒计时/每周循环；右上角滑入弹窗，背景/主图/提示音/停留时长可定制。", "三套主题：扁平化 / 毛玻璃 / 自定义；强调色、高度、圆角都可调。", "本地、轻量、可扩展。⌘⇧Space 随时唤起。"}
-- 每页停留 + 0.8s 溶解，使转场落在分镜时间点，总长约 30s
set delaysList to {2.4, 3.4, 4.0, 3.6, 3.6, 3.6, 3.8}

tell application id "com.apple.Keynote"
  activate
  set doc to make new document with properties {width:1920, height:1080}
  tell doc
    set s1 to slide 1
    set title showing of s1 to false
    set body showing of s1 to false
    set f1 to POSIX file (item 1 of pathsList)
    tell s1
      make new image with properties {file:f1, position:{0, 0}, width:1920, height:1080}
      set presenter notes to item 1 of notesList
    end tell
    repeat with i from 2 to count of pathsList
      set s to make new slide at end of slides
      set title showing of s to false
      set body showing of s to false
      set f to POSIX file (item i of pathsList)
      tell s
        make new image with properties {file:f, position:{0, 0}, width:1920, height:1080}
        set presenter notes to item i of notesList
      end tell
    end repeat
    repeat with i from 1 to count of slides
      set transition properties of slide i of doc to {transition effect:dissolve, transition duration:0.8, transition delay:(item i of delaysList), automatic transition:true}
    end repeat
  end tell
  save doc in (POSIX file (keyPath as text))
  export doc to (POSIX file (moviePath as text)) as QuickTime movie with properties {movie format:native size, movie framerate:FPS30, movie codec:h264}
  close doc saving no
end tell
return "ok"
