-- Intercept keys that AeroSpace cannot bind directly or that need macOS's real AX focus:
-- - Cmd+Tab / Cmd+Shift+Tab: macOS reserves Cmd+Tab at the system level.
-- - Cmd+F / Ctrl+Option+F: AeroSpace's focus cache can lag behind macOS AXFocusedWindow
--   on newly opened Firefox windows (Cmd+N), and floating windows ignore AeroSpace's
--   isFullscreen flag unless temporarily tiled (restored to floating on exit).

hs.autoLaunch(true)
require("hs.ipc")

local aerospace = "/opt/homebrew/bin/aerospace"
local borderColorScript = os.getenv("HOME") .. "/.config/aerospace/border-color.sh"
local focusScript = os.getenv("HOME") .. "/.config/aerospace/focus.sh"
local floatDir = "/tmp/aerospace-fs-float"
local nativeFloatDir = "/tmp/aerospace-native-float"
local unmanagedFsDir = "/tmp/aerospace-unmanaged-fs"
local outerGap = 14
local tabKeyCode = hs.keycodes.map.tab
local fKeyCode = hs.keycodes.map.f

local borderRefreshTimer = nil

local function refreshBorderColor(wid)
    if borderRefreshTimer then
        borderRefreshTimer:stop()
        borderRefreshTimer = nil
    end
    local args = {}
    if wid and wid > 0 then
        args = { tostring(wid) }
    else
        local w = hs.window.focusedWindow()
        if w and w:id() and w:id() > 0 then
            args = { tostring(w:id()) }
        end
    end
    hs.task.new(borderColorScript, nil, args):start()
end

local function scheduleBorderColorRefresh(delay)
    if borderRefreshTimer then
        borderRefreshTimer:stop()
    end
    borderRefreshTimer = hs.timer.doAfter(delay or 0.02, function()
        borderRefreshTimer = nil
        refreshBorderColor()
    end)
end

-- Global so border-color.sh can restore floating geometry via `hs -c` when a
-- full-mode floating window loses fullscreen through focus change, a new window,
-- or macOS native fullscreen exit.
function restoreFloatingFrame(wid, x, y, w, h)
    local win = hs.window.get(wid)
    if win then
        win:setFrame({ x = x, y = y, w = w, h = h }, 0)
    end
end

-- Global so border-color.sh can snapshot a floating window's frame before it
-- enters macOS native fullscreen (only writes when the window is not fullscreen).
function saveFloatingFrame(wid)
    local win = hs.window.get(wid)
    if not win or win:isFullScreen() then return end
    local frame = win:frame()
    if not frame or frame.w <= 0 or frame.h <= 0 then return end
    local path = nativeFloatDir .. "/" .. wid
    local f = io.open(path, "r")
    if not f then return end
    local line = f:read("*l")
    f:close()
    if not line or not line:match("^floating") then return end
    local out = io.open(path, "w")
    if out then
        out:write(string.format("floating %g %g %g %g\n", frame.x, frame.y, frame.w, frame.h))
        out:close()
    end
end

local function readSavedFloat(wid)
    local f = io.open(floatDir .. "/" .. wid, "r")
    if not f then return nil end
    local line = f:read("*l")
    f:close()
    if not line then return nil end
    local x, y, w, h = line:match("^(%-?%d+%.?%d*) (%-?%d+%.?%d*) (%-?%d+%.?%d*) (%-?%d+%.?%d*)$")
    if not x then return nil end
    return { x = tonumber(x), y = tonumber(y), w = tonumber(w), h = tonumber(h) }
end

local function writeSavedFloat(wid, frame)
    hs.fs.mkdir(floatDir)
    local f = io.open(floatDir .. "/" .. wid, "w")
    if f then
        f:write(string.format("%g %g %g %g\n", frame.x, frame.y, frame.w, frame.h))
        f:close()
    end
end

local function clearSavedFloat(wid)
    os.remove(floatDir .. "/" .. wid)
end

local function readUnmanagedFs(wid)
    local f = io.open(unmanagedFsDir .. "/" .. wid, "r")
    if not f then return nil end
    local line = f:read("*l")
    f:close()
    if not line then return nil end
    local x, y, w, h = line:match("^(%-?%d+%.?%d*) (%-?%d+%.?%d*) (%-?%d+%.?%d*) (%-?%d+%.?%d*)$")
    if not x then return nil end
    return { x = tonumber(x), y = tonumber(y), w = tonumber(w), h = tonumber(h) }
end

local function writeUnmanagedFs(wid, frame)
    hs.fs.mkdir(unmanagedFsDir)
    local f = io.open(unmanagedFsDir .. "/" .. wid, "w")
    if f then
        f:write(string.format("%g %g %g %g\n", frame.x, frame.y, frame.w, frame.h))
        f:close()
    end
end

local function clearUnmanagedFs(wid)
    os.remove(unmanagedFsDir .. "/" .. wid)
end

local function toggleUnmanagedFullscreen(win, wid)
    local saved = readUnmanagedFs(wid)
    if saved then
        clearUnmanagedFs(wid)
        win:setFrame({ x = saved.x, y = saved.y, w = saved.w, h = saved.h }, 0)
        refreshBorderColor(wid)
        return
    end

    local ax = hs.axuielement.windowElement(win)
    if not ax or not ax:isAttributeSettable("AXSize") then
        refreshBorderColor(wid)
        return
    end

    local orig = win:frame()
    local scr = win:screen()
    if not orig or not scr then
        refreshBorderColor(wid)
        return
    end

    local vf = scr:frame()
    local fullFrame = {
        x = vf.x + outerGap,
        y = vf.y + outerGap,
        w = vf.w - 2 * outerGap,
        h = vf.h - 2 * outerGap,
    }
    writeUnmanagedFs(wid, orig)
    win:setFrame(fullFrame, 0)

    local after = win:frame()
    if after
        and math.abs(after.w - orig.w) < 5
        and math.abs(after.h - orig.h) < 5
        and math.abs(after.w - fullFrame.w) > 40
    then
        clearUnmanagedFs(wid)
    end
    refreshBorderColor(wid)
end

local function toggleFullscreen(attempt)
    local win = hs.window.focusedWindow()
    local wid = win and win:id()
    if not wid or wid <= 0 then
        hs.task.new(aerospace, nil, {
            "eval", "fullscreen && run-callback on-focus-changed"
        }):start()
        return
    end

    if win:isFullScreen() then
        win:setFullScreen(false)
        return
    end

    if readUnmanagedFs(wid) then
        toggleUnmanagedFullscreen(win, wid)
        return
    end

    local frame = win:frame()
    local saved = readSavedFloat(wid)

    if saved then
        clearSavedFloat(wid)
        local expr = "focus --window-id " .. wid
            .. " && ((test %{window-is-fullscreen} = true"
            .. " && fullscreen off --window-id " .. wid
            .. " && layout floating --window-id " .. wid
            .. " && echo -- RESTORED_FLOAT)"
            .. " || (test %{window-layout} = floating"
            .. " && layout tiling --window-id " .. wid
            .. " && fullscreen on --window-id " .. wid
            .. " && echo -- FLOATED_TO_FS)"
            .. " || (fullscreen --window-id " .. wid .. "; true))"
            .. " && run-callback on-focus-changed"

        hs.task.new(aerospace, function(exitCode, stdOut)
            if exitCode == 0 and stdOut then
                if stdOut:find("RESTORED_FLOAT", 1, true) then
                    hs.timer.doAfter(0.02, function()
                        restoreFloatingFrame(wid, saved.x, saved.y, saved.w, saved.h)
                    end)
                elseif stdOut:find("FLOATED_TO_FS", 1, true) and frame then
                    writeSavedFloat(wid, frame)
                end
            elseif exitCode ~= 0 and attempt == 1 then
                writeSavedFloat(wid, saved)
                hs.timer.doAfter(0.15, function()
                    toggleFullscreen(2)
                end)
            end
        end, { "eval", expr }):start()
        return
    end

    local expr = "focus --window-id " .. wid
        .. " && ((test %{window-layout} = floating"
        .. " && layout tiling --window-id " .. wid
        .. " && fullscreen on --window-id " .. wid
        .. " && echo -- FLOATED_TO_FS)"
        .. " || (fullscreen --window-id " .. wid .. "; true))"
        .. " && run-callback on-focus-changed"

    hs.task.new(aerospace, function(exitCode, stdOut)
        if exitCode == 0 and stdOut and stdOut:find("FLOATED_TO_FS", 1, true) and frame then
            writeSavedFloat(wid, frame)
        elseif exitCode ~= 0 then
            local app = win:application()
            if attempt == 1 and app and app:bundleID() == "org.mozilla.firefox" then
                hs.timer.doAfter(0.15, function()
                    toggleFullscreen(2)
                end)
            else
                toggleUnmanagedFullscreen(win, wid)
            end
        end
    end, { "eval", expr }):start()
end

-- Keep the eventtap in a global variable so Lua garbage collection does not stop it.
cmdTabTap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(event)
    local keyCode = event:getKeyCode()
    local flags = event:getFlags()

    if keyCode == tabKeyCode and flags.cmd and not flags.alt and not flags.ctrl and not flags.fn then
        local direction = flags.shift and "dfs-prev" or "dfs-next"
        local focusCmd = "focus " .. direction .. " --boundaries-action wrap-around-the-workspace"
        -- Fast path for non-fullscreen tiled windows; delegate fullscreen and floating
        -- windows to focus.sh so hover windows stay floating without breaking full mode.
        local expr = "test %{window-is-fullscreen} = false"
            .. " && test-not %{window-layout} = floating"
            .. " && " .. focusCmd
        hs.task.new(aerospace, function(exitCode)
            if exitCode ~= 0 then
                hs.task.new(focusScript, nil, { direction }):start()
            end
        end, { "eval", expr }):start()
        return true
    end

    if keyCode == fKeyCode and not flags.shift and not flags.fn then
        local isCmdF = flags.cmd and not flags.alt and not flags.ctrl
        local isCtrlAltF = flags.ctrl and flags.alt and not flags.cmd
        if isCmdF or isCtrlAltF then
            -- Run outside the eventtap callback so a slow AX query cannot time out the tap.
            hs.timer.doAfter(0, function()
                toggleFullscreen(1)
            end)
            return true
        end
    end

    return false
end)

cmdTabTap:start()

-- Refresh active border color and restore floating layout on macOS Space changes
-- (entering/exiting native fullscreen, where AeroSpace does not always emit
-- on-focus-changed for the same window and animation duration varies).
local spaceTimers = {}
local function refreshBorderColorAsync()
    refreshBorderColor()
end

spacesWatcher = hs.spaces.watcher.new(function()
    for _, t in ipairs(spaceTimers) do
        t:stop()
    end
    spaceTimers = {}
    refreshBorderColorAsync()
    for _, delay in ipairs({ 0.25, 0.65, 1.1 }) do
        table.insert(spaceTimers, hs.timer.doAfter(delay, refreshBorderColorAsync))
    end
end)

spacesWatcher:start()

-- Keep border color accurate when focus moves to/from windows AeroSpace does not
-- track (e.g. menubar/accessory apps such as Tailscale), which float by default.
-- Also cap newly created Preview (Aperçu) windows to 70% of the visible screen
-- and center them in-process via AXWindowCreated + AXResized (during the first
-- 450 ms after creation) to catch Preview's post-load resize immediately.
local previewBundleID = "com.apple.Preview"
local floatMaxRatio = 0.70
local centeredPreviewWindows = {}
local previewWindowBorn = {}
local previewAdjusting = false
local previewObserver = nil
local previewObserverPid = nil

local function adjustPreviewAx(ax, win, recheck)
    if not ax or previewAdjusting then return false end
    if recheck and next(hs.eventtap.checkMouseButtons()) ~= nil then return true end
    if win and win:isFullScreen() then return true end

    local role = ax:attributeValue("AXRole")
    local subrole = ax:attributeValue("AXSubrole")
    local ident = ax:attributeValue("AXIdentifier") or ""
    local isPanel = (ident == "open-panel" or ident == "save-panel")
    local isSheet = (role == "AXSheet" or subrole == "AXSheet")

    if not isPanel and not isSheet and (role ~= "AXWindow" or subrole == "AXFloatingWindow") then
        return true
    end

    local scr = (win and win:screen()) or hs.screen.mainScreen()
    if not scr then return false end
    local sf = scr:frame()
    local pos = ax:attributeValue("AXPosition")
    local sz = ax:attributeValue("AXSize")
    if not pos or not sz or sz.w <= 0 or sz.h <= 0 then return false end

    local maxW = math.floor(sf.w * floatMaxRatio)
    local maxH = math.floor(sf.h * floatMaxRatio)
    local tol = recheck and 20 or 1
    local nw, nh = sz.w, sz.h

    if isPanel then
        if sz.w > maxW + tol - 1 then nw = maxW end
        if sz.h > maxH + tol - 1 then nh = maxH end
    elseif sz.w > maxW + tol - 1 or sz.h > maxH + tol - 1 then
        local scale = math.min(maxW / sz.w, maxH / sz.h)
        nw = math.floor(sz.w * scale)
        nh = math.floor(sz.h * scale)
    end

    local needResize = (math.abs(nw - sz.w) > tol or math.abs(nh - sz.h) > tol)
    local canResize = ax:isAttributeSettable("AXSize")
    local canMove = (not isSheet) and ax:isAttributeSettable("AXPosition")

    previewAdjusting = true
    if needResize and canResize then
        ax:setAttributeValue("AXSize", { w = nw, h = nh })
        if nw < 520 then
            local actual = ax:attributeValue("AXSize")
            if actual and actual.w > nw then
                nw = actual.w
            end
        end
    end

    if canMove then
        local nx = math.floor(sf.x + (sf.w - nw) / 2)
        local ny = math.floor(sf.y + (sf.h - nh) / 2)
        if math.abs(pos.x - nx) > tol or math.abs(pos.y - ny) > tol then
            ax:setAttributeValue("AXPosition", { x = nx, y = ny })
        end
    end
    previewAdjusting = false

    local wid = win and win:id()
    if wid and wid > 0 then
        saveFloatingFrame(wid)
    end
    return true
end

local function handlePreviewWindow(ax, win)
    if not ax and win then
        ax = hs.axuielement.windowElement(win)
    end
    if not ax then return end
    if not win and ax.asHSWindow then
        win = ax:asHSWindow()
    end
    local wid = win and win:id()
    local now = hs.timer.secondsSinceEpoch()
    if wid and wid > 0 then
        if centeredPreviewWindows[wid] then return end
        centeredPreviewWindows[wid] = true
        previewWindowBorn[wid] = now
    end

    if previewObserver then
        pcall(function() previewObserver:addWatcher(ax, "AXResized") end)
    end

    if adjustPreviewAx(ax, win, false) then
        hs.timer.doAfter(0.15, function()
            local w = (wid and wid > 0 and hs.window.get(wid)) or win
            local curAx = (w and hs.axuielement.windowElement(w)) or ax
            adjustPreviewAx(curAx, w, true)
        end)
    elseif wid and wid > 0 then
        centeredPreviewWindows[wid] = nil
        previewWindowBorn[wid] = nil
        hs.timer.doAfter(0.03, function()
            local w = hs.window.get(wid)
            if w then handlePreviewWindow(nil, w) end
        end)
    end
end

local function handlePreviewResized(ax)
    if not ax or previewAdjusting then return end
    local win = ax.asHSWindow and ax:asHSWindow() or nil
    local wid = win and win:id()
    local now = hs.timer.secondsSinceEpoch()
    if wid and wid > 0 then
        local born = previewWindowBorn[wid]
        if not born then
            -- Window resized before AXWindowCreated recorded it (e.g. cold launch).
            previewWindowBorn[wid] = now
            centeredPreviewWindows[wid] = true
        elseif now - born > 0.45 then
            -- Ignore later manual resizes by the user.
            return
        end
    end
    adjustPreviewAx(ax, win, true)
end

local function detachPreviewObserver()
    if previewObserver then
        pcall(function() previewObserver:stop() end)
        previewObserver = nil
        previewObserverPid = nil
    end
end

local function attachPreviewObserver(app, handleExisting)
    if not app then return end
    local pid = app:pid()
    if not pid or pid <= 0 then return end
    if previewObserver and previewObserverPid == pid then
        if handleExisting then
            local appAx = hs.axuielement.applicationElement(app)
            for _, wAx in ipairs((appAx and appAx:attributeValue("AXWindows")) or {}) do
                handlePreviewWindow(wAx, nil)
            end
        end
        return
    end

    detachPreviewObserver()
    local ok, obs = pcall(hs.axuielement.observer.new, pid)
    local appAx = hs.axuielement.applicationElement(app)
    if not ok or not obs or not appAx then return end

    obs:callback(function(_, element, notification)
        if not element then return end
        if notification == "AXWindowCreated" then
            handlePreviewWindow(element, nil)
        elseif notification == "AXResized" then
            handlePreviewResized(element)
        end
    end)
    local added = pcall(function()
        obs:addWatcher(appAx, "AXWindowCreated")
    end)
    if not added then return end
    pcall(function()
        obs:addWatcher(appAx, "AXResized")
    end)

    obs:start()
    previewObserver = obs
    previewObserverPid = pid

    if handleExisting then
        for _, wAx in ipairs(appAx:attributeValue("AXWindows") or {}) do
            handlePreviewWindow(wAx, nil)
        end
    end
end

local existingPreview = hs.application.get(previewBundleID)
if existingPreview then
    attachPreviewObserver(existingPreview, false)
end

hs.window.filter.setLogLevel("error")
focusWindowFilter = hs.window.filter.new(true)
focusWindowFilter:subscribe(hs.window.filter.windowCreated, function(win)
    if not win then return end
    local app = win:application()
    if app and app:bundleID() == previewBundleID then
        attachPreviewObserver(app, false)
        handlePreviewWindow(nil, win)
    end
end)
focusWindowFilter:subscribe(hs.window.filter.windowFocused, function(win)
    local fw = hs.window.focusedWindow()
    if win and fw and win:id() == fw:id() and win:id() > 0 then
        scheduleBorderColorRefresh(0.015)
    end
end)
focusWindowFilter:subscribe(hs.window.filter.windowDestroyed, function(win)
    if win and win:id() and win:id() > 0 then
        clearUnmanagedFs(win:id())
        centeredPreviewWindows[win:id()] = nil
        previewWindowBorn[win:id()] = nil
    end
end)

appWatcher = hs.application.watcher.new(function(_, eventType, app)
    if eventType == hs.application.watcher.activated then
        scheduleBorderColorRefresh(0.02)
        if app and app:bundleID() == previewBundleID then
            attachPreviewObserver(app, false)
        end
    elseif eventType == hs.application.watcher.launching or eventType == hs.application.watcher.launched then
        if app and app:bundleID() == previewBundleID then
            attachPreviewObserver(app, true)
        end
    elseif eventType == hs.application.watcher.terminated then
        if app and app:bundleID() == previewBundleID then
            detachPreviewObserver()
        end
    end
end)
appWatcher:start()
