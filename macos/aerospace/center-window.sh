#!/bin/bash
# Size-cap and center a floating AeroSpace window on its screen's visible frame
# (below the menu bar, above the Dock).
#
# Usage:
#   center-window.sh [wid] [app_id]              Center and cap to 70% of screen
#                                                size (proportional for normal
#                                                windows, independent axes for
#                                                open/save panels).
#   center-window.sh --panel-only [wid] [app_id] Only apply to NSOpenPanel and
#                                                NSSavePanel (open-panel /
#                                                save-panel), including AXSheets.
# Reads AEROSPACE_WINDOW_ID if no window ID argument is given.

HS=/opt/homebrew/bin/hs # GUI apps do not have Homebrew in their PATH
panel_only=false
if [ "${1:-}" = --panel-only ]; then
	panel_only=true
	shift
fi

wid=${1:-${AEROSPACE_WINDOW_ID:-}}
app_id=${2:-}
[[ $wid =~ ^[0-9]+$ ]] || exit 0
if [ -n "$app_id" ] && [[ ! $app_id =~ ^[a-zA-Z0-9._-]+$ ]]; then
	app_id=
fi

"$HS" -c "
local wid = $wid
local appId = '$app_id'
local panelOnly = $panel_only
local maxRatio = 0.70

local function findPanelAx()
    if appId == '' then return nil end
    local app = hs.application.get(appId)
    if not app then return nil end
    local appAx = hs.axuielement.applicationElement(app)
    if not appAx then return nil end
    local wins = appAx:attributeValue('AXWindows') or {}
    for _, wAx in ipairs(wins) do
        local id = wAx:attributeValue('AXIdentifier') or ''
        if id == 'open-panel' or id == 'save-panel' then
            return wAx
        end
        local sheets = wAx:attributeValue('AXSheets') or {}
        for _, sAx in ipairs(sheets) do
            local sid = sAx:attributeValue('AXIdentifier') or ''
            if sid == 'open-panel' or sid == 'save-panel' then
                return sAx
            end
        end
    end
    return nil
end

local function adjust(checkMouse, recheck)
    if checkMouse and next(hs.eventtap.checkMouseButtons()) ~= nil then return 'done' end
    local w = hs.window.get(wid)
    local ax = w and hs.axuielement.windowElement(w) or nil
    if not ax and panelOnly then
        ax = findPanelAx()
    end
    if not ax then return 'retry' end
    if w and w:isFullScreen() then return 'skip' end

    local role = ax:attributeValue('AXRole')
    local subrole = ax:attributeValue('AXSubrole')
    local ident = ax:attributeValue('AXIdentifier') or ''
    local isPanel = (ident == 'open-panel' or ident == 'save-panel')
    local isSheet = (role == 'AXSheet' or subrole == 'AXSheet')

    if panelOnly and not isPanel then
        return 'skip'
    end
    if not isPanel and not isSheet and (role ~= 'AXWindow' or subrole == 'AXFloatingWindow') then
        return 'skip'
    end

    local scr = (w and w:screen()) or hs.screen.mainScreen()
    if not scr then return 'retry' end
    local sf = scr:frame()
    local pos = ax:attributeValue('AXPosition')
    local sz = ax:attributeValue('AXSize')
    if not pos or not sz or sz.w <= 0 or sz.h <= 0 then return 'retry' end

    local maxW = math.floor(sf.w * maxRatio)
    local maxH = math.floor(sf.h * maxRatio)
    local tol = recheck and 24 or 1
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
    local canResize = ax:isAttributeSettable('AXSize')
    local canMove = (not isSheet) and ax:isAttributeSettable('AXPosition')

    if needResize and canResize then
        ax:setAttributeValue('AXSize', { w = nw, h = nh })
        if nw < 520 then
            local actual = ax:attributeValue('AXSize')
            if actual and actual.w > nw then
                nw = actual.w
            end
        end
    end

    if canMove then
        local nx = math.floor(sf.x + (sf.w - nw) / 2)
        local ny = math.floor(sf.y + (sf.h - nh) / 2)
        if math.abs(pos.x - nx) > tol or math.abs(pos.y - ny) > tol then
            ax:setAttributeValue('AXPosition', { x = nx, y = ny })
        end
    end

    if w and saveFloatingFrame then
        saveFloatingFrame(wid)
    end
    return 'done'
end

local applied = false
local status = adjust(false, false)
if status == 'done' then
    applied = true
    hs.timer.doAfter(0.15, function() adjust(true, true) end)
elseif status == 'retry' then
    for _, delay in ipairs({ 0.03, 0.08, 0.18 }) do
        hs.timer.doAfter(delay, function()
            if not applied then
                if adjust(true, false) == 'done' then
                    applied = true
                    hs.timer.doAfter(0.12, function() adjust(true, true) end)
                end
            end
        end)
    end
end
" >/dev/null 2>&1 || true
