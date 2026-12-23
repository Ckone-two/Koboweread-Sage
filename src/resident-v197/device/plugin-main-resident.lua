-- WeRead 1.9.7 launcher entry: a copy of the 1.9.8 plugin (wereadlibra2)
-- with its own files (resident-v197/, v197-launch.state); see resident-v197/.
local Device = require("device")
if not Device:isKobo() then return { disabled = true } end
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local PluginShare = require("pluginshare")
local logger = require("logger")
local WeReadLab = WidgetContainer:extend { name = "wereadv197", is_doc_only = false }
local base = "/mnt/onboard/.adds/kobo-android-lab/"
local function read(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local value = f:read("*a")
    f:close()
    return value
end
local function stage()
    local value = read(base .. "v197-launch.state")
    return value and value:match("^stage=([%a_]+)\n") or "none"
end
local function controllerAlive()
    local owner = read(base .. "weread-launch.lock/owner")
    if not owner then return false end
    local pid, started, boot = owner:match("^(%d+)%s+(%d+)%s+([%x%-]+)%s*$")
    if not pid then return false end
    local current_boot = read("/proc/sys/kernel/random/boot_id")
    if not current_boot or current_boot:match("^(%S+)") ~= boot then return false end
    local stat = read("/proc/" .. pid .. "/stat")
    local tail = stat and stat:match("^%d+ %b() (.*)")
    if not tail then return false end
    local fields = {}
    for word in tail:gmatch("%S+") do fields[#fields+1] = word end
    return fields[1] ~= "Z" and fields[20] == started
end
local messages = {
    none = "尚未从此菜单运行微信读书。",
    starting = "微信读书正在启动，通常需要几分钟。",
    running = "微信读书正在运行。",
    restoring = "正在恢复 KOReader。",
    complete = "上次运行已正常结束并返回。",
    background = "Android 在后台常驻。从菜单“Android 启动器”进入无需重新启动。",
    failed = "上次启动或运行未完成，请保留设备上的诊断记录。",
}
local phases = {
    runtime_begin = "正在准备运行环境。",
    framework_begin = "正在启动 Android 系统。",
    app_launch_begin = "正在准备打开微信读书。",
    resident_home_ready = "Android 启动器已就绪，正在接入显示。",
    interactive_ready = "界面已显示，正在接入触控。",
}
local failures = {
    [10] = "阅读环境初始化未完成。",
    [57] = "微信读书发生崩溃。",
    [61] = "微信读书未能在等待时间内显示界面。",
    [110] = "联网诊断未通过。",
    [114] = "阅读触控尚未就绪。",
    [117] = "微信读书在阅读时发生崩溃。",
    [118] = "阅读环境意外中断。",
    [119] = "触控连接中断。",
    [120] = "阅读环境可用空间不足，无法启动。",
    [126] = "阅读环境引导未完成。",
    [128] = "阅读服务未能就绪，请重试启动。",
    [129] = "微信读书响应超时，已返回 KOReader。",
}
local ctl = base .. "resident-v197/resident-ctl.sh"
local suspend_request = base .. "resident-v197-suspend-request"
-- The forwarder holds the keys while Android is in front, so KOReader never
-- sees the sleep cover there (2026-12-06). Before each return to Android the
-- plugin writes KOReader's own setting for it, read by resident-loop.sh:
-- "ignore" ("Ignore all sleepcover events") keeps Android in front when the
-- cover closes; otherwise the cover hands over to KOReader to suspend.
local function writeSleepCover()
    local f = io.open(base .. "resident-v197-sleepcover", "w")
    if not f then return end
    f:write(G_reader_settings:isTrue("ignore_power_sleepcover") and "ignore\n" or "suspend\n")
    f:close()
end
-- Request "<owner> <reason>": idle (only on battery, as before), power (a
-- short press in Android) or cover (the sleep cover closed in Android).
function WeReadLab:suspendIfRequested()
    local request = read(suspend_request)
    if not request then return end
    os.remove(suspend_request)
    local state = read(base .. "resident-v197-state") or ""
    local owner, reason = request:match("^(%d+) (%a+)\n$")
    if not owner then owner, reason = request:match("^(%d+)\n$"), "idle" end
    if not owner or (reason ~= "idle" and reason ~= "power" and reason ~= "cover" and reason ~= "lowbattery") then return end
    if reason == "lowbattery" then
        if state:match("^state=background\n") and state:match("\nowner=(%d+)\n") == owner and controllerAlive() then
            self:askLowBattery(true)
        end
        return
    end
    if state:match("^state=background\n") and state:match("\nowner=(%d+)\n") == owner
        and controllerAlive() and (reason ~= "idle" or not Device:getPowerDevice():isCharging()) then
        logger.info("WeReadLab197 suspend", reason)
        self.idle_suspend_session = state
        -- KOReader's own handling of a closed cover: the power key does not
        -- wake it until the cover opens (not with "ignore sleepcover wakeup").
        if reason == "cover" and not G_reader_settings:isTrue("ignore_open_sleepcover") then
            Device.is_cover_closed = true
        end
        UIManager:suspend()
    end
end
-- Low battery (resident-loop.sh stopped Android below the limit, 2026-12-06).
local function lowBatteryNotice()
    local seen = read(base .. "resident-v197-lowbattery")
    if not seen then return false end
    os.remove(base .. "resident-v197-lowbattery")
    UIManager:show(InfoMessage:new { text = "电量低，已自动关闭 Android，避免没电时损坏阅读环境。\n\n请先充电。" })
    return true
end
-- Below the limit on battery: low, limit, level (as resident-loop.sh decides).
local function batteryTooLow()
    local power = Device:getPowerDevice()
    if power:isCharging() or read(base .. "fast-v197/lowbattery-disabled") then return false end
    local limit = tonumber((read(base .. "fast-v197/lowbattery-percent") or ""):match("^(%d+)")) or 10
    if limit < 4 or limit > 49 then limit = 10 end
    local level = power:getCapacity() or 100
    return level < limit, limit, level
end
local lowbattery_ack = base .. "resident-v197-lowbattery-ack"
local function residentState()
    if not read(ctl) then return "none" end
    local p = io.popen("/bin/sh " .. ctl .. " status 2>/dev/null")
    if not p then return "none" end
    local value = p:read("*l") or "none"
    p:close()
    return value
end
-- Before KOReader quits for any reason (exit, restart, USB mass storage,
-- power-off, reboot), stop a resident Android and wait for its full cleanup.
local function shutdownResident()
    local state = residentState()
    if state == "none" then return end
    local message = InfoMessage:new { text = "正在关闭后台 Android，请稍候…" }
    UIManager:show(message)
    pcall(function() UIManager:forceRePaint() end)
    local ok = os.execute("/bin/sh " .. ctl .. " shutdown 90 </dev/null >/dev/null 2>&1")
    logger.info("WeReadLab197 resident shutdown before quit", state, ok)
    UIManager:close(message)
end
-- Low battery (2026-12-06, the user's choice): reading on a plane or away from
-- a charger must stay possible. Below the limit the user decides: close
-- Android, or go on reading until 3 %, where it is closed without asking.
-- handoff: resident-loop.sh brought KOReader to the front to ask; with no
-- answer in 30 s Android is closed. Otherwise (opening it from KOReader)
-- nothing happens without an answer. "Go on" leaves resident-v197-lowbattery-ack,
-- which the loop removes on a charger or above the limit.
function WeReadLab:askLowBattery(handoff, on_continue)
    local ConfirmBox = require("ui/widget/confirmbox")
    local _, limit, level = batteryTooLow()
    local answered = false
    local box
    local function close_android()
        shutdownResident()
        UIManager:show(InfoMessage:new { text = "已关闭 Android。请尽快充电。", timeout = 5 })
    end
    local function go_on()
        local f = io.open(lowbattery_ack, "w")
        if f then f:write(tostring(level), "\n"); f:close() end
        logger.info("WeReadLab197 low battery: go on reading", level)
        if on_continue then on_continue() return end
        writeSleepCover()
        if os.execute("/bin/sh " .. ctl .. " foreground </dev/null >/dev/null 2>&1") == 0 then self:holdAwake(15) end
    end
    box = ConfirmBox:new {
        text = "电量只剩 " .. tostring(level or "?") .. "%（低于 " .. limit .. "%）。\n\n"
            .. "关闭 Android 可以避免没电时损坏阅读环境。继续阅读的话，电量降到 3% 时会自动关闭。"
            .. (handoff and "\n\n30 秒内不选择，将自动关闭 Android。" or ""),
        ok_text = "继续阅读",
        cancel_text = handoff and "关闭 Android" or "取消",
        dismissable = false,
        ok_callback = function() answered = true; go_on() end,
        cancel_callback = function()
            answered = true
            if handoff then close_android() end
        end,
    }
    UIManager:show(box)
    if handoff then
        UIManager:scheduleIn(30, function()
            if answered then return end
            answered = true
            UIManager:close(box)
            logger.info("WeReadLab197 low battery: no answer, closing Android", level)
            close_android()
        end)
    end
end
-- Kobo Sage (2026-12-23): its gpio-keys driver reports a press from the
-- wakeup interrupt while still suspended; a short press that ends during the
-- resume raises it twice, so KOReader got two power releases: resume, then
-- suspend at once. With Android about to come back this looked like a hang
-- (00:34, 00:54). Within 1.5 s of a resume that brings Android back, a power
-- release that would suspend again is dropped.
if not PluginShare.kobo_resident_v197_power_wrapped and UIManager.event_handlers
    and UIManager.event_handlers.PowerRelease then
    PluginShare.kobo_resident_v197_power_wrapped = true
    local original_release = UIManager.event_handlers.PowerRelease
    UIManager.event_handlers.PowerRelease = function(...)
        local resumed = PluginShare.kobo_resident_v197_resumed_at
        if resumed and not Device.screen_saver_mode then
            local time = require("ui/time")
            if time.since(resumed) < time.s(1.5) then
                PluginShare.kobo_resident_v197_resumed_at = nil
                UIManager:unschedule(UIManager.poweroff_action)
                logger.info("WeReadLab197 power release right after resume ignored")
                return
            end
        end
        return original_release(...)
    end
end
if not PluginShare.kobo_resident_v197_quit_wrapped then
    PluginShare.kobo_resident_v197_quit_wrapped = true
    local original_quit = UIManager.quit
    UIManager.quit = function(...)
        local ok, err = pcall(shutdownResident)
        if not ok then logger.warn("WeReadLab197 resident shutdown failed", err) end
        return original_quit(...)
    end
end
-- Free space in the Android image, recorded by the session script when it
-- mounts and unmounts the image. Below 200 MB, warn (sessions stop by
-- themselves under 64 MB).
local function spaceWarning()
    local kb = tonumber((read(base .. "resident-v197/image-free-kb") or ""):match("^(%d+)"))
    if kb and kb < 204800 then
        return "注意：Android 镜像剩余空间只有 " .. math.floor(kb / 1024) .. " MB，低于 64 MB 时将无法启动，请及时清理或扩容。"
    end
end
-- Memory warning (2026-11-01): Android here runs with little memory to spare
-- (507 MB, no swap). Anything else holding RAM makes WeRead thrash: ~100 MB of
-- files left in /tmp (a tmpfs) turned 5 s book opens into a minute. Checked
-- when Android is started or brought back: /tmp use, KOReader's own memory,
-- and, before a fresh start, available memory (about 390 MB normally).
local function memoryWarning(fresh)
    local notes = {}
    local p = io.popen("df -k /tmp 2>/dev/null")
    local out = p and p:read("*a") or ""
    if p then p:close() end
    local used = tonumber(out:match("\n%S+%s+%d+%s+(%d+)"))
    if used and used > 20480 then
        notes[#notes + 1] = "设备的 /tmp 占用了 " .. math.floor(used / 1024) .. " MB 内存（/tmp 存在内存里），微信读书可能明显变慢；重启设备可清空。"
    end
    local rss = tonumber((read("/proc/self/status") or ""):match("VmRSS:%s+(%d+)"))
    if rss and rss > 81920 then
        notes[#notes + 1] = "KOReader 当前占用 " .. math.floor(rss / 1024) .. " MB 内存，微信读书可能变慢；可先关闭正在看的文档。"
    end
    if fresh then
        local avail = tonumber((read("/proc/meminfo") or ""):match("MemAvailable:%s+(%d+)"))
        if avail and avail < 337920 then
            notes[#notes + 1] = "当前可用内存只有 " .. math.floor(avail / 1024) .. " MB（通常约 390 MB），微信读书可能明显变慢。"
        end
    end
    if #notes > 0 then return "注意：" .. table.concat(notes, "\n") end
end
local function warnings(fresh)
    local space, memory = spaceWarning(), memoryWarning(fresh)
    if space and memory then return space .. "\n\n" .. memory end
    return space or memory
end
local function statusText()
    local value = read(base .. "v197-launch.state") or ""
    local current = stage()
    local text = messages[current] or "暂时无法读取运行状态。"
    if current == "starting" then
        local phase = value:match("\nphase=([%a_]+)\n")
        if phases[phase] then text = phases[phase] end
        local started = tonumber(value:match("\nstarted_uptime=([%d%.]+)\n"))
        local uptime = tonumber((read("/proc/uptime") or ""):match("^([%d%.]+)"))
        if started and uptime and started > 0 and uptime >= started then
            text = text .. "\n本轮已等待 " .. math.floor(uptime - started) .. " 秒。"
        end
    elseif current == "failed" then
        local code = tonumber(value:match("\nexit=(%d+)\n"))
        if code then text = (failures[code] or "启动或运行未完成。") .. "\n错误码：" .. code .. "。" end
    end
    local warn = warnings(false)
    if warn then text = text .. "\n\n" .. warn end
    return text
end
function WeReadLab:closeProgress()
    if self.progress_widget then
        self.progress_widget.dismiss_callback = nil
        UIManager:close(self.progress_widget)
        self.progress_widget = nil
    end
end
-- Startup screen (2026-12-10, after the design board "启动"): a full page
-- with the share done, a 20-segment bar, the remaining time and the five
-- steps. The share is estimated from the phase and the time since the start
-- (measured: Android has the screen about 15 s after the start).
local STARTUP_SECONDS = 15
local startup_steps = {
    { "runtime_begin", "准备运行环境", 3 },
    { "framework_begin", "启动 Android 系统", 20 },
    { "app_launch_begin", "打开微信读书", 78 },
    { "resident_home_ready", "接入屏幕与触控", 88 },
    { nil, "回到上次阅读的位置", 97 },
}
local function startupShare(phase, started)
    local index = 1
    for i, step in ipairs(startup_steps) do if step[1] == phase then index = i end end
    local uptime = tonumber((read("/proc/uptime") or ""):match("^([%d.]+)"))
    local elapsed = (uptime and started and uptime > started) and (uptime - started) or 0
    local floor, cap = startup_steps[index][3], startup_steps[index + 1][3] - 1
    local share = math.floor(elapsed / STARTUP_SECONDS * 100)
    share = math.max(floor, math.min(cap, share))
    local left = math.ceil(STARTUP_SECONDS - elapsed)
    return share, index, left >= 1 and ("约 " .. left .. " 秒") or "请稍候"
end
local function startupPage(phase, started, on_tap)
    local Blitbuffer = require("ffi/blitbuffer")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local BottomContainer = require("ui/widget/container/bottomcontainer")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local TextWidget = require("ui/widget/textwidget")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local LineWidget = require("ui/widget/linewidget")
    local Widget = require("ui/widget/widget")
    local Screen = Device.screen
    local W, H = Screen:getWidth(), Screen:getHeight()
    -- Board pixels (720 wide) to screen pixels, and to KOReader font sizes
    -- (Font:getFace scales its size by Screen:scaleBySize).
    local k = W / 720
    local function px(v) return math.max(1, math.floor(v * k + 0.5)) end
    local font_scale = Screen:scaleBySize(1000) / 1000
    local function face(name, size) return Font:getFace(name, math.floor(size * k / font_scale + 0.5)) end
    local ink, mid = Blitbuffer.COLOR_BLACK, Blitbuffer.Color8(0x5a)
    local share, current, left = startupShare(phase, started)
    local function text(value, name, size, color, bold)
        return TextWidget:new { text = value, face = face(name, size), fgcolor = color or ink, bold = bold }
    end
    local function rule(thick, width)
        return LineWidget:new { background = ink, dimen = Geom:new { w = width, h = px(thick) } }
    end
    local inner = W - px(80) * 2
    -- The bar: a 1.5 px frame, 20 segments, one per 5 %.
    local Bar = Widget:extend {}
    function Bar:getSize() return Geom:new { w = inner, h = px(18) } end
    function Bar:paintTo(bb, x, y)
        local w, h, b, pad = inner, px(18), px(1.5), px(2)
        self.dimen = Geom:new { x = x, y = y, w = w, h = h }
        bb:paintRect(x, y, w, h, ink)
        bb:paintRect(x + b, y + b, w - 2 * b, h - 2 * b, Blitbuffer.COLOR_WHITE)
        local n, gap = 20, pad
        local seg = (w - 2 * b - 2 * pad - (n - 1) * gap) / n
        for i = 0, math.floor(share / 5) - 1 do
            bb:paintRect(x + b + pad + math.floor(i * (seg + gap)), y + b + pad, math.floor(seg), h - 2 * b - 2 * pad, ink)
        end
    end
    local big = HorizontalGroup:new { align = "bottom",
        text(tostring(share), "infont", 72, ink),
        text("%", "infont", 32, ink),
    }
    local head_row = OverlapGroup:new { dimen = Geom:new { w = inner, h = big:getSize().h },
        LeftContainer:new { dimen = Geom:new { w = inner, h = big:getSize().h }, big },
        RightContainer:new { dimen = Geom:new { w = inner, h = big:getSize().h },
            VerticalGroup:new { VerticalSpan:new { width = big:getSize().h - px(22) }, text(left, "infont", 14, mid) } },
    }
    local steps = VerticalGroup:new { align = "left", rule(2, inner) }
    for i, step in ipairs(startup_steps) do
        local done, now = i < current, i == current
        local color = (done or now) and ink or mid
        local row_h = px(46)
        table.insert(steps, HorizontalGroup:new { align = "center",
            LeftContainer:new { dimen = Geom:new { w = px(44), h = row_h }, text(tostring(i), "infont", 13, mid) },
            LeftContainer:new { dimen = Geom:new { w = inner - px(44) - px(72), h = row_h }, text(step[2], "cfont", 17, color, now) },
            RightContainer:new { dimen = Geom:new { w = px(72), h = row_h }, text(done and "完成" or now and "进行中" or "—", "cfont", 13, color, now) },
        })
        table.insert(steps, rule(1, inner))
    end
    local top = VerticalGroup:new { align = "left",
        text("COLD START", "infont", 13, mid),
        VerticalSpan:new { width = px(10) },
        text("正在打开微信读书", "cfont", 40, ink, true),
        VerticalSpan:new { width = px(56) },
        head_row,
        VerticalSpan:new { width = px(16) },
        Bar:new {},
        VerticalSpan:new { width = px(48) },
        steps,
    }
    local note = TextBoxWidget:new {
        text = "首次登录后，请等待书架同步和书籍下载。\n休眠超过 8 分钟后后台会自动关闭以省电，重新打开大约需要 15 秒。",
        face = face("cfont", 13), fgcolor = mid, width = inner,
    }
    local page = InputContainer:new { dimen = Geom:new { x = 0, y = 0, w = W, h = H }, covers_fullscreen = true,
        FrameContainer:new { width = W, height = H, padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE,
            OverlapGroup:new { dimen = Geom:new { w = W, h = H },
                FrameContainer:new { padding = 0, bordersize = 0, padding_top = px(120), padding_left = px(80), top },
                BottomContainer:new { dimen = Geom:new { w = W, h = H - px(48) },
                    FrameContainer:new { padding = 0, bordersize = 0, padding_left = px(80), note } },
            },
        },
    }
    page.ges_events = { Tap = { GestureRange:new { ges = "tap", range = page.dimen } } }
    function page:onTap() on_tap(); return true end
    return page
end
function WeReadLab:showStartupCard(phase)
    local value = read(base .. "v197-launch.state") or ""
    local started = tonumber(value:match("\nstarted_uptime=([%d.]+)\n"))
    if self.progress_widget and self.progress_widget.startup_page and self.progress_phase == phase
        and self.progress_share == startupShare(phase, started) then return end
    local shown = self.progress_widget and self.progress_widget.startup_page and self.progress_widget
    local ok, page = pcall(startupPage, phase, started, function()
        self:closeProgress(); self.show_progress = false
    end)
    self.progress_phase = phase
    self.progress_share = startupShare(phase, started)
    -- Already on screen: swap its content and repaint in place (no close,
    -- which would show KOReader underneath for a moment).
    if ok and shown then
        shown[1] = page[1]
        UIManager:setDirty(shown, "ui")
        return
    end
    self:closeProgress()
    if not ok then
        logger.warn("WeReadLab197 startup page failed", page)
        self.progress_widget = InfoMessage:new {
            text = "微信读书\n\n" .. (phases[phase] or "正在准备运行环境。")
                .. "\n\n首次登录后，请等待书架同步和书籍下载。",
            dismiss_callback = function() self.progress_widget = nil; self.show_progress = false end,
        }
        UIManager:show(self.progress_widget)
        return
    end
    page.startup_page = true
    self.progress_widget = page
    UIManager:show(page, "full")
end
function WeReadLab:showStartupFailure()
    local ButtonDialog = require("ui/widget/buttondialog")
    local value = read(base .. "v197-launch.state") or ""
    local phase = value:match("\nphase=([%a_]+)\n")
    local code = tonumber(value:match("\nexit=(%d+)\n"))
    local summary = failures[code] or "微信读书启动未完成。"
    local dialog
    dialog = ButtonDialog:new {
        title = summary .. "\n" .. (phases[phase] or "正在准备运行环境。"),
        buttons = {
            {
                { text = "重试", callback = function()
                    if residentState() ~= "none" or controllerAlive()
                        or read(base .. "weread-launch.lock/owner") then
                        UIManager:show(InfoMessage:new { text = "正在清理上一次会话，请稍后重试。", timeout = 4 })
                        return
                    end
                    UIManager:close(dialog)
                    if self.startup_tuning then self:openTuning() else self:openResident() end
                end },
                { text = "返回 KOReader", callback = function() UIManager:close(dialog) end },
            },
            {
                { text = "查看错误码", callback = function()
                    UIManager:show(InfoMessage:new { text = "错误码 " .. tostring(code or "未知") })
                end },
            },
        },
    }
    UIManager:show(dialog)
end
function WeReadLab:updateProgress()
    if not self.show_progress then return end
    if stage() ~= "starting" then
        if controllerAlive() then self:closeProgress() end
        return
    end
    local phase = (read(base .. "v197-launch.state") or ""):match("\nphase=([%a_]+)\n")
    -- The startup page also moves on within a phase (its share and time).
    if self.progress_widget and self.progress_phase == phase and not self.progress_widget.startup_page then return end
    self:showStartupCard(phase)
end
-- Edge swipes in Android set the light behind KOReader's back, and KOReader
-- keeps its own copy of brightness and warmth: take the hardware values over
-- on return, so its menus show them and its next change starts from them.
local function readWhite()
    local fs = Device.frontlight_settings or {}
    return tonumber((read(fs.frontlight_white or "/sys/class/backlight/mxc_msp430.0/brightness") or ""):match("%d+"))
end
-- Hardware brightness when Android took the screen (rememberFrontlight), so
-- that a light nobody changed in Android leaves KOReader's state alone.
local white_at_launch
local function rememberFrontlight()
    white_at_launch = Device:hasFrontlight() and readWhite() or nil
end
local function syncFrontlight()
    if not Device:hasFrontlight() then return end
    local powerd = Device:getPowerDevice()
    local fs = Device.frontlight_settings or {}
    local white = readWhite()
    local before = powerd:frontlightIntensity()
    local launched_with = white_at_launch
    white_at_launch = nil
    -- Koboweread-Colour: a light that is merely off reads 0. Setting the
    -- intensity to 0 lost the remembered level, and KOReader then saved 0 (also
    -- into Nickel's FrontLightLevel), so turning the light on stayed dark.
    -- 0 now means "off" (level kept), and an unchanged light is left alone.
    if white and white ~= launched_with then
        if white == 0 then
            if powerd:isFrontlightOn() then powerd:turnOffFrontlight() end
        else
            if white ~= before then powerd:setIntensity(white) end
            if not powerd:isFrontlightOn() then powerd:turnOnFrontlight() end
        end
    end
    local mixer = Device:hasNaturalLight() and fs.frontlight_mixer and fs.nl_max
        and tonumber((read(fs.frontlight_mixer) or ""):match("%d+"))
    local warmth = powerd:frontlightWarmth()
    if mixer then
        local native = fs.nl_inverted and fs.nl_max - mixer or mixer
        -- KOReader's scale is finer (0-100): leave it alone when it maps to the same step.
        if powerd:toNativeWarmth(warmth) ~= native then powerd:setWarmth(powerd:fromNativeWarmth(native)) end
    end
    logger.info("WeReadLab197 frontlight synced", before, "->", powerd:frontlightIntensity(), warmth, "->", powerd:frontlightWarmth())
    -- The Wi-Fi switch in the Android launcher (2026-12-07) changes the Wi-Fi
    -- while KOReader is stopped: take its real state over, so suspend and
    -- resume (auto_restore_wifi) follow what the reader chose there.
    pcall(function()
        local NetworkMgr = require("ui/network/manager")
        NetworkMgr:queryNetworkState()
        -- auto_restore_wifi follows wifi_was_on, which only KOReader's own
        -- menu clears: without this a Wi-Fi switched off in Android came back
        -- on at the next wake (2026-12-13), and page-turn standby needs it off.
        local on = NetworkMgr:getWifiState() and true or false
        NetworkMgr.wifi_was_on = on
        if on then G_reader_settings:makeTrue("wifi_was_on") else G_reader_settings:makeFalse("wifi_was_on") end
        logger.info("WeReadLab197 wifi synced", on and "on" or "off")
    end)
end
function WeReadLab:releaseAwake()
    if not self.keep_awake then return end
    UIManager:unschedule(self.monitor_task)
    self:closeProgress()
    self.show_progress = false
    -- Activity took place in the local Android window while KOReader was paused.
    -- Reset the original idle timer before restoring its normal policy.
    UIManager.event_hook:execute("InputEvent")
    local shared = self.awake_token
    shared.count = shared.count - 1
    if shared.count == 0 and PluginShare.kobo_weread_awake == shared then
        PluginShare.pause_auto_suspend = shared.previous
        PluginShare.kobo_weread_awake = nil
    end
    self.awake_token = nil
    UIManager:allowStandby()
    self.keep_awake = false
    if shared.count == 0 then logger.info("WeReadLab197 idle policy released") end
end
function WeReadLab:holdAwake(grace)
    if self.keep_awake then return end
    self.keep_awake = true
    self.launch_grace = grace or 0
    -- The public session state when the grace began (see monitor_task).
    self.awake_state = read(base .. "resident-v197-state")
    local shared = PluginShare.kobo_weread_awake
    if not shared then
        shared = { count = 0, previous = PluginShare.pause_auto_suspend }
        PluginShare.kobo_weread_awake = shared
        logger.info("WeReadLab197 idle policy acquired")
    end
    shared.count = shared.count + 1
    self.awake_token = shared
    PluginShare.pause_auto_suspend = true
    UIManager:preventStandby()
    self.monitor_task = function()
        -- Restart or odex compile from the launcher's 阅读优化 page
        -- (relaunch.sh, 2026-11-11): the session has ended and starts again
        -- by itself; say so and keep the Kobo awake until it does.
        local relaunch = (read(base .. "resident-v197/relaunch.state") or ""):match("^(%a+)")
        if relaunch then
            self.launch_grace = 0
            if self.relaunch_shown ~= relaunch then
                self:closeProgress()
                self.relaunch_shown = relaunch
                self.progress_widget = InfoMessage:new {
                    text = relaunch == "compiling" and "正在重新编译加速文件，通常约一两分钟，完成后自动打开微信读书。\n\n期间请不要关机。"
                        or "正在重启微信读书，设置随之生效，约 1 分钟后自动打开。",
                    dismiss_callback = function() self.progress_widget = nil end,
                }
                UIManager:show(self.progress_widget)
            end
            self.show_progress = true
            UIManager:scheduleIn(2, self.monitor_task)
            return
        end
        if self.relaunch_shown then
            self.relaunch_shown = nil
            self.launch_grace = 5
        end
        -- A resident Android in the background must not keep the Kobo awake.
        -- Koboweread-Sage (2026-12-05): back from the background, KOReader is
        -- paused as soon as Android is in front, often before stage() leaves
        -- "background", so the grace was not cleared; after the exit key it ran
        -- out tick by tick (26 s with the old screen, and the next power press
        -- suspended KOReader). A changed state file that says background
        -- means Android went to the front and came back: release now.
        local public = read(base .. "resident-v197-state")
        local returned = public ~= self.awake_state and public ~= nil and public:match("^state=background\n") ~= nil
        if controllerAlive() and stage() ~= "background" then
            self.launch_grace = 0
        elseif self.launch_grace > 0 and not returned then
            self.launch_grace = self.launch_grace - 1
        else
            local show_failure = self.show_progress and stage() == "failed"
            self:releaseAwake()
            -- Kobo Sage (sunxi): the bridge cannot restore KOReader's screen
            -- (no shared framebuffer there), so KOReader repaints all of it.
            if (read(base .. "device-profile") or ""):match("^sage") then
                UIManager:setDirty("all", "full")
            end
            if show_failure then self:showStartupFailure() end
            lowBatteryNotice()
            local ok, err = pcall(syncFrontlight)
            if not ok then logger.warn("WeReadLab197 frontlight sync failed", err) end
            self:suspendIfRequested()
            return
        end
        self:updateProgress()
        UIManager:scheduleIn(2, self.monitor_task)
    end
    UIManager:scheduleIn(2, self.monitor_task)
end
-- Deep sleep with Android in the background (2026-12-07, the user's wish:
-- closing Android by hand is a chore for the reader): once the device has
-- slept for sleep-close-minutes (default 8, 0 = off) the RTC wakes it, Android
-- is closed in the dark and KOReader suspends again 30 s later (Kobo's
-- checkUnexpectedWakeup). On the next wake KOReader offers to open WeRead.
local function sleepCloseSeconds()
    local value = tonumber((read(base .. "fast-v197/sleep-close-minutes") or ""):match("^(%d+)") or "") or 8
    if value < 1 or value > 120 then return 0 end
    return value * 60
end
function WeReadLab:onSuspend()
    local wakeup = Device.wakeup_mgr
    if self.sleep_close_task and wakeup then
        pcall(function() wakeup:removeTasks(nil, self.sleep_close_task) end)
    end
    self.sleep_close_task = nil
    local seconds = sleepCloseSeconds()
    if not wakeup or seconds == 0 or residentState() ~= "background" then return end
    local plugin = self
    self.sleep_close_task = function()
        plugin.sleep_close_task = nil
        if residentState() ~= "background" then return end
        local ok = os.execute("/bin/sh " .. ctl .. " shutdown 90 </dev/null >/dev/null 2>&1")
        plugin.sleep_closed = true
        plugin.idle_suspend_session = nil
        logger.info("WeReadLab197 Android closed after deep sleep", ok, residentState())
    end
    local ok, err = pcall(function() wakeup:addTask(seconds, self.sleep_close_task) end)
    logger.info("WeReadLab197 sleep close scheduled", seconds, ok, err)
end
function WeReadLab:offerReopen()
    self.sleep_closed = nil
    UIManager:scheduleIn(1, function()
        if residentState() ~= "none" then return end
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = "休眠时间较长，后台 Android 已自动关闭以省电。\n\n要重新打开微信读书吗？",
            ok_text = "打开微信读书",
            cancel_text = "留在 KOReader",
            ok_callback = function() self:openResident() end,
        })
    end)
end
function WeReadLab:onResume()
    if self.sleep_close_task and Device.wakeup_mgr then
        local task = self.sleep_close_task
        pcall(function() Device.wakeup_mgr:removeTasks(nil, task) end)
        self.sleep_close_task = nil
    end
    if self.sleep_closed then
        self.idle_suspend_session = nil
        self:offerReopen()
        return
    end
    local session = self.idle_suspend_session
    self.idle_suspend_session = nil
    if not session then return end
    PluginShare.kobo_resident_v197_resumed_at = require("ui/time").now()
    -- Let KOReader restore its screen and finish handling the wake event.
    UIManager:scheduleIn(1, function()
        -- Asleep again in that second (2026-12-23, 00:34 and 00:54: a second
        -- power release right after the wake): bringing Android to the front
        -- then left WeRead under KOReader's screensaver with the frontlight
        -- off, which looked like a hang. Keep the session for the next resume.
        if Device.screen_saver_mode then
            self.idle_suspend_session = session
            logger.info("WeReadLab197 asleep again after resume, foreground deferred")
            return
        end
        if read(base .. "resident-v197-state") ~= session or not controllerAlive()
            or residentState() ~= "background" then return end
        writeSleepCover()
        if os.execute("/bin/sh " .. ctl .. " foreground </dev/null >/dev/null 2>&1") == 0 then
            self:holdAwake(15)
            logger.info("WeReadLab197 restoring foreground after idle suspend")
        end
    end)
end
-- Koboweread-Colour: "微信读书" on the Kobo home screen (NickelMenu, see
-- nickelmenu-weread) leaves a one-shot request and starts KOReader; open the
-- launcher once KOReader is up and online. A request older than two minutes
-- (KOReader did not get this far last time) is dropped.
local autostart_request = "/tmp/wereadkobo-autostart"
local function takeAutostart()
    local lfs = require("libs/libkoreader-lfs")
    local made = lfs.attributes(autostart_request, "modification")
    if not made then return false end
    os.remove(autostart_request)
    return os.time() - made <= 120
end
function WeReadLab:init()
    self.ui.menu:registerToMainMenu(self)
    if controllerAlive() and stage() ~= "background" then self:holdAwake(0) end
    if takeAutostart() then
        logger.info("WeReadLab197 autostart requested from the Kobo home screen")
        -- Opened once: as soon as KOReader is online, or after 25 s whatever the
        -- network (2026-12-06: twice the online callback never came after the
        -- Wi-Fi came up, at 11:13 and 12:15; away from Wi-Fi, or with the Wi-Fi
        -- prompt declined, WeRead must open too; it reads downloaded books offline).
        local opened = false
        local function open(why)
            if opened then return end
            opened = true
            logger.info("WeReadLab197 autostart opening", why)
            self:openResident()
        end
        local NetworkMgr = require("ui/network/manager")
        -- 2026-12-06: with the Wi-Fi off and KOReader set to ask, KOReader's own
        -- prompt gave no sign after "Cancel" and WeRead opened only 25 s later.
        -- Ask here instead: "离线打开" opens at once (downloaded books read offline).
        local asking = false
        UIManager:scheduleIn(1, function()
            if opened then return end
            local action = G_reader_settings:readSetting("wifi_enable_action") or "prompt"
            local ok, wifi_on = pcall(function() return NetworkMgr:isWifiOn() end)
            if action == "prompt" and ok and not wifi_on then
                asking = true
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = "要打开 Wi-Fi 吗？\n\n不打开也可以离线阅读已下载的书。",
                    ok_text = "打开 Wi-Fi",
                    cancel_text = "离线打开",
                    dismissable = false,
                    ok_callback = function()
                        asking = false
                        logger.info("WeReadLab197 autostart turning the Wi-Fi on")
                        NetworkMgr:toggleWifiOn(function() open("online") end)
                    end,
                    cancel_callback = function()
                        asking = false
                        open("offline")
                    end,
                })
            else
                NetworkMgr:runWhenOnline(function() open("online") end)
            end
        end)
        -- KOReader restoring the Wi-Fi by itself at start can take the place of
        -- runWhenOnline's own connection, whose callback then never runs (12:25:
        -- connected at +11 s, opened only at +25 s): also look every 2 s.
        local waited = 0
        local function poll()
            if opened then return end
            -- No fallback while the Wi-Fi question waits for an answer.
            if asking then UIManager:scheduleIn(2, poll) return end
            waited = waited + 2
            local ok, connected = pcall(function() return NetworkMgr:isConnected() end)
            if ok and connected then open("connected")
            elseif waited >= 24 then open("timeout")
            else UIManager:scheduleIn(2, poll) end
        end
        UIManager:scheduleIn(3, poll)
    end
end
-- KOReader stays in memory, stopped, while Android runs (no swap, 507 MB).
-- Drop its rendered-page cache and collect garbage first, so the memory goes
-- to Android; the screen is restored from a framebuffer copy on return, and
-- pages are rendered again when needed. Off: resident-v197/koclear-disabled.
local function rssKB()
    local f = io.open("/proc/self/status", "r")
    if not f then return 0 end
    local s = f:read("*a"); f:close()
    return tonumber(s:match("VmRSS:%s*(%d+)")) or 0
end
local function freeReaderMemory()
    if read(base .. "resident-v197/koclear-disabled") then return end
    local before = rssKB()
    pcall(function() require("document/doccache"):clear() end)
    collectgarbage(); collectgarbage()
    logger.info("WeReadLab197 reader memory released", before, rssKB())
end
-- The other WeRead version's launcher (1.8.8 resident-v188/; 1.9.8 was removed 2026-11-11)
-- share the Android runtime: stop whichever is running first.
local others = { { "resident-v188/resident-ctl.sh", "1.8.8" } }
local function stopOther()
    for _, o in ipairs(others) do
        local other_ctl = base .. o[1]
        if read(other_ctl) then
            local p = io.popen("/bin/sh " .. other_ctl .. " status 2>/dev/null")
            local state = p and p:read("*l") or "none"
            if p then p:close() end
            if state ~= "none" then
                local message = InfoMessage:new { text = "正在关闭微信读书 " .. o[2] .. " 的后台 Android…" }
                UIManager:show(message)
                pcall(function() UIManager:forceRePaint() end)
                local ok = os.execute("/bin/sh " .. other_ctl .. " shutdown 90 </dev/null >/dev/null 2>&1")
                logger.info("WeReadLab197 other version stopped", other_ctl, state, ok)
                UIManager:close(message)
            end
        end
    end
end
-- "重新编译加速文件" (2026-11-10): WeRead's speed-profile odex is compiled on
-- the device from the methods ART recorded during reading. compile-menu.sh
-- runs fast-v197/compile-speed-profile.sh detached (about a minute, Android
-- closed) and logs to compile-menu.log; the menu polls that log, keeps the
-- Kobo awake meanwhile and shows the result.
local compile_log = base .. "resident-v197/compile-menu.log"
local function compileState()
    local log = read(compile_log)
    if not log then return "never" end
    local code = log:match("\nCOMPILE_MENU_DONE code=(%d+)")
    if code then return "done", tonumber(code), log end
    local boot = (read("/proc/sys/kernel/random/boot_id") or ""):match("^(%S+)")
    if boot and log:match("^COMPILE_MENU_BEGIN boot=(%S+)") == boot then return "running", nil, log end
    return "interrupted", nil, log
end
local function compileResult(code, log)
    if code == 0 and log:match("FAST_COMPILE_OUTPUT_BYTES=") then
        local bytes = tonumber(log:match("FAST_COMPILE_OUTPUT_BYTES=(%d+)")) or 0
        local seconds = tonumber(log:match("FAST_COMPILE_RESULT code=0 seconds=([%d%.]+)")) or 0
        return "加速文件已重新编译（" .. math.floor(bytes / 1048576) .. " MB，用时 " .. math.floor(seconds) .. " 秒）。下次启动微信读书生效。"
    elseif log:match("FAST_COMPILE_NO_PROFILE") then
        return "还没有阅读记录可用。请先正常阅读一段时间，再重新编译。"
    elseif log:match("COMPILE_REFUSED_IMAGE_UNCLEAN") then
        return "上次微信读书没有正常关闭。请先启动一次微信读书（启动时会自动检查并修复），正常关闭后台 Android，再重新编译。"
    elseif log:match("COMPILE_REFUSED_") then
        return "Android 还在运行，或上次没有清理完。请先“关闭后台 Android”，再重新编译。"
    elseif log:match("KERNEL_MODULES_MISSING") then
        return "当前固件没有对应的内核模块，无法编译。"
    elseif log:match("FAST_COMPILE_LOW_IMAGE_SPACE") then
        return "Android 镜像剩余空间不足，无法编译。"
    end
    return "编译没有完成（代码 " .. tostring(code) .. "）。原来的加速文件已保留，可稍后重试。"
end
function WeReadLab:watchCompile()
    if self.compile_task then return end
    UIManager:preventStandby()
    local previous = PluginShare.pause_auto_suspend
    PluginShare.pause_auto_suspend = true
    self.compile_task = function()
        local state, code, log = compileState()
        if state == "running" then
            UIManager:scheduleIn(3, self.compile_task)
            return
        end
        self.compile_task = nil
        PluginShare.pause_auto_suspend = previous
        UIManager:allowStandby()
        logger.info("WeReadLab197 compile finished", state, code)
        UIManager:show(InfoMessage:new { text = state == "done" and compileResult(code, log) or "编译被中断，原来的加速文件已保留。" })
    end
    UIManager:scheduleIn(3, self.compile_task)
end
function WeReadLab:compileOdex()
    if compileState() == "running" then
        self:watchCompile()
        UIManager:show(InfoMessage:new { text = "正在重新编译加速文件，通常约一两分钟，完成后会提示。", timeout = 5 })
        return
    end
    if residentState() ~= "none" or controllerAlive() then
        UIManager:show(InfoMessage:new { text = "请先“关闭后台 Android”，再重新编译。", timeout = 5 })
        return
    end
    if not read(base .. "resident-v197/compile-menu.sh") or not read(base .. "fast-v197/compile-speed-profile.sh") then
        UIManager:show(InfoMessage:new { text = "编译脚本尚未安装。", timeout = 5 })
        return
    end
    os.remove(compile_log)
    os.execute("/usr/bin/setsid " .. base .. "fd-clean-exec /bin/sh " .. base .. "resident-v197/compile-menu.sh </dev/null >/dev/null 2>&1 &")
    self:watchCompile()
    UIManager:show(InfoMessage:new { text = "已开始重新编译加速文件，通常约一两分钟，完成后会提示。\n\n期间请不要启动微信读书，也不要关机。", timeout = 8 })
end
function WeReadLab:openResident(tuning)
    -- A leftover from a 阅读优化 start that never got going.
    if not tuning then os.remove(base .. "resident-v197/tuning-once") end
    writeSleepCover()
    lowBatteryNotice()
    local low, _, level = batteryTooLow()
    if low and level <= 3 then
        UIManager:show(InfoMessage:new { text = "电量只剩 " .. level .. "%，请先充电再打开微信读书。", timeout = 5 })
        return
    end
    if low and not read(lowbattery_ack) then
        self:askLowBattery(false, function() self:openResident(tuning) end)
        return
    end
    if compileState() == "running" then
        self:watchCompile()
        UIManager:show(InfoMessage:new { text = "正在重新编译加速文件，请等它完成后再启动。", timeout = 5 })
        return
    end
    stopOther()
    freeReaderMemory()
    rememberFrontlight()
    local state = residentState()
    if state == "background" then
        if os.execute("/bin/sh " .. ctl .. " foreground </dev/null >/dev/null 2>&1") == 0 then
            self:holdAwake(15)
            local warn = warnings(false)
            UIManager:show(InfoMessage:new { text = "正在切换到 Android…" .. (warn and ("\n\n" .. warn) or ""), timeout = warn and 6 or 3 })
        else
            UIManager:show(InfoMessage:new { text = "无法切换到后台 Android，请查看运行状态。", timeout = 5 })
        end
        return
    end
    if state ~= "none" or controllerAlive() then
        UIManager:show(InfoMessage:new { text = statusText(), timeout = 5 })
        return
    end
    if not read(base .. "resident-v197/launch-resident.sh") then
        UIManager:show(InfoMessage:new { text = "启动文件尚未安装。", timeout = 5 })
        return
    end
    self:holdAwake(5)
    self.show_progress = true
    self.startup_tuning = tuning
    os.execute("/usr/bin/setsid " .. base .. "fd-clean-exec /bin/sh " .. base .. "resident-v197/launch-resident.sh </dev/null >/dev/null 2>&1 &")
    self:showStartupCard("runtime_begin")
end
-- "阅读优化" (2026-11-11): the launcher's settings page. On a fresh start the
-- automatic WeRead start is skipped once (tuning-once, read by
-- resident-loop.sh): it would take the screen's input from the launcher.
-- With Android in the background the host brings the launcher's page up.
function WeReadLab:openTuning()
    if compileState() == "running" then
        self:watchCompile()
        UIManager:show(InfoMessage:new { text = "正在重新编译加速文件，请等它完成后再进入。", timeout = 5 })
        return
    end
    writeSleepCover()
    local state = residentState()
    if state == "background" then
        if os.execute("/bin/sh " .. ctl .. " tuning </dev/null >/dev/null 2>&1") == 0 then
            self:holdAwake(15)
            UIManager:show(InfoMessage:new { text = "正在切换到启动器的阅读优化页…", timeout = 3 })
        else
            UIManager:show(InfoMessage:new { text = "无法切换到后台 Android，请查看运行状态。", timeout = 5 })
        end
        return
    end
    if state ~= "none" or controllerAlive() then
        UIManager:show(InfoMessage:new { text = statusText(), timeout = 5 })
        return
    end
    local f = io.open(base .. "resident-v197/tuning-once", "w")
    if f then f:write("1\n"); f:close() end
    self:openResident(true)
end
function WeReadLab:stopResident()
    local state = residentState()
    if state == "none" then
        UIManager:show(InfoMessage:new { text = "后台没有常驻的 Android。", timeout = 4 })
        return
    end
    shutdownResident()
    UIManager:show(InfoMessage:new { text = residentState() == "none" and "后台 Android 已关闭。" or "已请求关闭，正在清理。", timeout = 4 })
end
function WeReadLab:onCloseWidget() self:releaseAwake() end
-- Kobo power-off/reboot run "poweroff -f"/"reboot" one second after these
-- events, without init unmounting anything: stop Android first.
function WeReadLab:onPowerOff() pcall(shutdownResident) end
function WeReadLab:onReboot() pcall(shutdownResident) end
function WeReadLab:setDisplayProfile(value)
    if value ~= "classic" and value ~= "reagl" and value ~= "reagl-text" then return end
    if controllerAlive() then
        UIManager:show(InfoMessage:new { text = "请在阅读结束后切换显示效果。", timeout = 5 })
        return
    end
    local f = io.open(base .. "resident-v197/display-profile", "w")
    if not f then
        UIManager:show(InfoMessage:new { text = "无法保存显示选项。", timeout = 5 })
        return
    end
    local ok = f:write(value .. "\n")
    local closed = f:close()
    UIManager:show(InfoMessage:new { text = ok and closed and "已保存，下次启动微信读书生效。" or "保存显示选项失败。", timeout = 5 })
end
local function displayProfile()
    local value = (read(base .. "resident-v197/display-profile") or "reagl-text"):match("^([^\r\n]+)")
    -- "fast4" (DU4) was removed: the panel did not show its updates. The
    -- launcher runs a leftover setting as the default.
    if value == "fast4" then return "reagl-text" end
    return value
end
function WeReadLab:addToMainMenu(items)
    items.weread_v197 = {
        text = "微信读书 1.9.7（启动器）",
        sorting_hint = "more_tools",
        sub_item_table = {
            { text = "Android 启动器（常驻，热启动）", callback = function() self:openResident() end },
            { text = "阅读优化（启动器设置页）", callback = function() self:openTuning() end },
            { text = "关闭后台 Android", callback = function() self:stopResident() end, separator = true },
            { text = "显示效果", sub_item_table = {
                { text = "标准（原显示方式）", checked_func = function() return displayProfile() == "classic" end, callback = function() self:setDisplayProfile("classic") end },
                { text = "REAGL（减少残影）", checked_func = function() return displayProfile() == "reagl" end, callback = function() self:setDisplayProfile("reagl") end },
                { text = "REAGL＋文字增强", checked_func = function() return displayProfile() == "reagl-text" end, callback = function() self:setDisplayProfile("reagl-text") end },
            } },
            { text = "重新编译加速文件（约一两分钟）", callback = function() self:compileOdex() end },
            { text = "操作说明", callback = function()
                UIManager:show(InfoMessage:new { text = "竖屏、按钮位于右侧：上键下一页，下键上一页，短按松手翻页；设备倒过来拿时画面、触摸和按键随之翻转。\n\n下一页键按住满 1 秒：立即全刷。上一页键按住满 3 秒后松手：PNG 截图保存到安装目录的 snapshot 文件夹。下一页键按住满 5 秒后松手：回到 Android 启动器。\n\n按键一侧的屏幕边缘上下滑动调亮度，另一侧调色温。\n\n同时按住两个翻页键满 2 秒后松开：返回 Android 启动器。\n\n长按左上角两秒后松手，或按电源键并松手：返回 KOReader，Android 保留在后台，可正常休眠，再次从菜单进入无需重新启动。\n\n退出、重启 KOReader、连接 USB 存储、关机前会自动关闭 Android。", timeout = 30 })
            end },
            {
                text = "查看运行状态",
                callback = function()
                    UIManager:show(InfoMessage:new { text = statusText(), timeout = 8 })
                end,
            },
        },
    }
end
return WeReadLab
