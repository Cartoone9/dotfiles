-- Directional focus switching while a window is maximized or fullscreen.
-- Hyprland's built-in movefocus treats a maximized window's box as the full
-- monitor (missing tiled siblings) and movefocus_cycles_fullscreen only cycles
-- linearly. This module tracks underlying tiled geometry so ALT+H/J/K/L moves
-- full mode across siblings in 2D, letting misc.on_focus_under_fullscreen = 1
-- hand the maximize/fullscreen state over to the chosen neighbor.

local M = {}

local saved_boxes = {}

local function window_box(w)
  if not w or not w.at or not w.size then return nil end
  local x, y = w.at.x, w.at.y
  local width, height = w.size.x, w.size.y
  if not x or not y or not width or not height or width <= 0 or height <= 0 then
    return nil
  end
  return { x = x, y = y, w = width, h = height }
end

local function overlap_ratio(a, b)
  if not a or not b then return 0 end
  local ox = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
  local oy = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
  if ox <= 0 or oy <= 0 then return 0 end
  local min_area = math.min(a.w * a.h, b.w * b.h)
  if min_area <= 0 then return 0 end
  return (ox * oy) / min_area
end

local function work_area(mon, fallback_box)
  if mon and mon.width and mon.height then
    local res = mon.reserved or {}
    local rl = res.left or 0
    local rt = res.top or 0
    local rr = res.right or 0
    local rb = res.bottom or 0
    local w = mon.width - rl - rr
    local h = mon.height - rt - rb
    if w > 0 and h > 0 then
      return { x = (mon.x or 0) + rl, y = (mon.y or 0) + rt, w = w, h = h }
    end
  end
  return fallback_box
end

-- Find the largest axis-aligned rectangle inside `outer` not covered by `boxes`.
-- Used as a fallback to recover the maximized window's tiled slot if the config
-- was reloaded while maximized or if windows opened/closed while maximized.
local function find_uncovered_rect(outer, boxes)
  if not outer or outer.w <= 0 or outer.h <= 0 then return nil end
  local ox1, oy1 = outer.x, outer.y
  local ox2, oy2 = outer.x + outer.w, outer.y + outer.h
  local xset = { [ox1] = true, [ox2] = true }
  local yset = { [oy1] = true, [oy2] = true }

  local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
  end

  for _, b in ipairs(boxes) do
    xset[clamp(b.x, ox1, ox2)] = true
    xset[clamp(b.x + b.w, ox1, ox2)] = true
    yset[clamp(b.y, oy1, oy2)] = true
    yset[clamp(b.y + b.h, oy1, oy2)] = true
  end

  local xs, ys = {}, {}
  for x in pairs(xset) do xs[#xs + 1] = x end
  for y in pairs(yset) do ys[#ys + 1] = y end
  table.sort(xs)
  table.sort(ys)

  local nx, ny = #xs - 1, #ys - 1
  if nx <= 0 or ny <= 0 then return nil end

  local free = {}
  for j = 1, ny do
    free[j] = {}
    local cy = (ys[j] + ys[j + 1]) * 0.5
    for i = 1, nx do
      local cx = (xs[i] + xs[i + 1]) * 0.5
      local hit = false
      for _, b in ipairs(boxes) do
        if cx >= b.x and cx <= b.x + b.w and cy >= b.y and cy <= b.y + b.h then
          hit = true
          break
        end
      end
      free[j][i] = not hit
    end
  end

  local best_area, best = 0, nil
  for top = 1, ny do
    local col_ok = {}
    for i = 1, nx do col_ok[i] = true end
    for bot = top, ny do
      local h = ys[bot + 1] - ys[top]
      local run_start = nil
      for i = 1, nx + 1 do
        if i <= nx then col_ok[i] = col_ok[i] and free[bot][i] end
        if i <= nx and col_ok[i] then
          if not run_start then run_start = i end
        elseif run_start then
          local w = xs[i] - xs[run_start]
          local area = w * h
          if area > best_area then
            best_area = area
            best = { x = xs[run_start], y = ys[top], w = w, h = h }
          end
          run_start = nil
        end
      end
    end
  end
  return best
end

-- Pick the best neighbor in `direction` ("l", "r", "u", "d") from `cur_box`.
-- `siblings` is a list of `{ win = HL.Window, box = {x, y, w, h} }`.
local function find_neighbor_in_dir(cur, cur_box, siblings, direction)
  local ax1, ay1 = cur_box.x, cur_box.y
  local ax2, ay2 = cur_box.x + cur_box.w, cur_box.y + cur_box.h
  local acx, acy = ax1 + cur_box.w * 0.5, ay1 + cur_box.h * 0.5
  local cur_floating = cur.floating and true or false
  local tol = 4

  -- Pass 1: strict directional neighbors (separated on primary axis, overlapping on
  -- perpendicular axis). Handles all tiled adjacencies in dwindle, master, scrolling.
  local candidates = {}
  local min_dist = math.huge

  for _, entry in ipairs(siblings) do
    local w, b = entry.win, entry.box
    local bx1, by1, bx2, by2 = b.x, b.y, b.x + b.w, b.y + b.h
    local dist, overlap

    if direction == "r" then
      if bx1 >= ax2 - tol then
        overlap = math.min(ay2, by2) - math.max(ay1, by1)
        dist = math.max(0, bx1 - ax2)
      end
    elseif direction == "l" then
      if bx2 <= ax1 + tol then
        overlap = math.min(ay2, by2) - math.max(ay1, by1)
        dist = math.max(0, ax1 - bx2)
      end
    elseif direction == "d" then
      if by1 >= ay2 - tol then
        overlap = math.min(ax2, bx2) - math.max(ax1, bx1)
        dist = math.max(0, by1 - ay2)
      end
    elseif direction == "u" then
      if by2 <= ay1 + tol then
        overlap = math.min(ax2, bx2) - math.max(ax1, bx1)
        dist = math.max(0, ay1 - by2)
      end
    end

    if overlap and overlap > 0 then
      if dist < min_dist then min_dist = dist end
      candidates[#candidates + 1] = {
        win = w,
        dist = dist,
        overlap = overlap,
        fhid = w.focus_history_id or 1e9,
        same_float = ((w.floating and true or false) == cur_floating),
        bcx = bx1 + b.w * 0.5,
        bcy = by1 + b.h * 0.5,
      }
    end
  end

  if #candidates > 0 then
    local edge_tol = 24
    local best = nil
    for _, c in ipairs(candidates) do
      if c.dist <= min_dist + edge_tol then
        if not best then
          best = c
        else
          local better = false
          if c.same_float ~= best.same_float then
            better = c.same_float
          elseif c.fhid ~= best.fhid then
            better = c.fhid < best.fhid
          elseif c.overlap ~= best.overlap then
            better = c.overlap > best.overlap
          else
            local cd = (c.bcx - acx) ^ 2 + (c.bcy - acy) ^ 2
            local bd = (best.bcx - acx) ^ 2 + (best.bcy - acy) ^ 2
            better = cd < bd
          end
          if better then best = c end
        end
      end
    end
    if best then return best.win end
  end

  -- Pass 2: floating fallback (90-degree cone from center). Never jump diagonally
  -- between two tiled windows that had no perpendicular overlap.
  local best_win, best_score = nil, math.huge
  for _, entry in ipairs(siblings) do
    local w, b = entry.win, entry.box
    if cur_floating or w.floating then
      local dx = (b.x + b.w * 0.5) - acx
      local dy = (b.y + b.h * 0.5) - acy
      local in_cone =
        (direction == "r" and dx > 0 and dx >= math.abs(dy)) or
        (direction == "l" and dx < 0 and -dx >= math.abs(dy)) or
        (direction == "d" and dy > 0 and dy >= math.abs(dx)) or
        (direction == "u" and dy < 0 and -dy >= math.abs(dx))
      if in_cone then
        local score = dx * dx + dy * dy
        if score < best_score then
          best_score = score
          best_win = w
        end
      end
    end
  end

  return best_win
end

-- Snapshot non-fullscreen windows on `ws`, ignoring any tiled window whose live
-- box still overlaps another tiled window or the fullscreen window's saved slot
-- (which happens briefly while a window animates back from fullscreen).
local function snapshot_workspace(ws)
  if not ws or not hl then return end
  local ok, wins = pcall(hl.get_workspace_windows, ws)
  if not ok or not wins then return end

  local entries = {}
  local fs_saved = nil
  for _, w in ipairs(wins) do
    local ok_w, addr, fs, mapped, hidden, floating = pcall(function()
      return w.address, w.fullscreen or 0, w.mapped, w.hidden, w.floating and true or false
    end)
    if ok_w and addr and mapped and not hidden then
      if fs ~= 0 then
        fs_saved = saved_boxes[addr]
      else
        local box = window_box(w)
        if box then
          entries[#entries + 1] = { addr = addr, box = box, floating = floating }
        end
      end
    end
  end

  for i, e in ipairs(entries) do
    local stale_anim = false
    if not e.floating and saved_boxes[e.addr] then
      if fs_saved and overlap_ratio(e.box, fs_saved) > 0.25 then
        stale_anim = true
      else
        for j, other in ipairs(entries) do
          if i ~= j and not other.floating and overlap_ratio(e.box, other.box) > 0.25 then
            stale_anim = true
            break
          end
        end
      end
    end
    if not stale_anim then
      saved_boxes[e.addr] = e.box
    end
  end
end

local function snapshot_all()
  if not hl then return end
  local ok, workspaces = pcall(hl.get_workspaces)
  if not ok or not workspaces then return end
  for _, ws in ipairs(workspaces) do
    snapshot_workspace(ws)
  end
end

local function resolve_cur_box(cur, ws, tiled_sibling_boxes)
  local saved = saved_boxes[cur.address]
  if cur.floating then
    return saved or window_box(cur)
  end

  if saved then
    local overlaps = false
    for _, sb in ipairs(tiled_sibling_boxes) do
      if overlap_ratio(saved, sb) > 0.25 then
        overlaps = true
        break
      end
    end
    if not overlaps then
      return saved
    end
  end

  if #tiled_sibling_boxes > 0 then
    local outer = work_area(ws and ws.monitor, window_box(cur))
    local hole = find_uncovered_rect(outer, tiled_sibling_boxes)
    if hole then
      saved_boxes[cur.address] = hole
      return hole
    end
  end

  return saved or window_box(cur)
end

-- Resolve sibling boxes, preferring saved_boxes if a tiled sibling is still
-- mid-animation overlapping `cur_box`.
local function resolve_siblings(cur, cur_box, raw_siblings)
  local resolved = {}
  for _, w in ipairs(raw_siblings) do
    local live = window_box(w)
    local saved = saved_boxes[w.address]
    local box = live
    if not w.floating and live and saved and cur_box then
      if overlap_ratio(live, cur_box) > 0.25 and overlap_ratio(saved, cur_box) <= 0.25 then
        box = saved
      end
    end
    if box then
      resolved[#resolved + 1] = { win = w, box = box }
    end
  end
  return resolved
end

function M.toggle_fullscreen(mode)
  local cur = hl.get_active_window()
  if cur and cur.workspace then
    snapshot_workspace(cur.workspace)
  end
  hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "toggle" }))
end

function M.focus(direction)
  local cur = hl.get_active_window()
  if not cur or (cur.fullscreen or 0) == 0 then
    hl.dispatch(hl.dsp.focus({ direction = direction }))
    return
  end

  local ws = cur.workspace
  if not ws then
    hl.dispatch(hl.dsp.focus({ direction = direction }))
    return
  end

  snapshot_workspace(ws)

  local ok, wins = pcall(hl.get_workspace_windows, ws)
  if not ok or not wins then
    hl.dispatch(hl.dsp.focus({ direction = direction }))
    return
  end

  local raw_siblings = {}
  local tiled_sibling_boxes = {}
  for _, w in ipairs(wins) do
    if w.address ~= cur.address and w.mapped and not w.hidden then
      raw_siblings[#raw_siblings + 1] = w
      if not w.floating then
        local b = window_box(w)
        if b then tiled_sibling_boxes[#tiled_sibling_boxes + 1] = b end
      end
    end
  end

  if #raw_siblings == 0 then
    hl.dispatch(hl.dsp.focus({ direction = direction }))
    return
  end

  local cur_box = resolve_cur_box(cur, ws, tiled_sibling_boxes)
  if not cur_box then
    hl.dispatch(hl.dsp.focus({ direction = direction }))
    return
  end

  local siblings = resolve_siblings(cur, cur_box, raw_siblings)
  local target = find_neighbor_in_dir(cur, cur_box, siblings, direction)
  if not target then
    hl.dispatch(hl.dsp.focus({ direction = direction }))
    return
  end

  -- Preserve the target's tiled box before it takes over maximize/fullscreen.
  for _, entry in ipairs(siblings) do
    if entry.win.address == target.address then
      saved_boxes[target.address] = entry.box
      break
    end
  end

  hl.dispatch(hl.dsp.focus({ window = "address:" .. target.address }))
  if target.floating then
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top" }))
  end
end

function M.setup()
  snapshot_all()

  hl.on("window.active", function(w)
    local ok, ws = pcall(function() return w and w.workspace end)
    if ok and ws then
      snapshot_workspace(ws)
    end
  end)

  hl.on("window.close", function(w)
    local ok, addr = pcall(function() return w and w.address end)
    if ok and addr then
      saved_boxes[addr] = nil
    end
  end)
end

-- Exposed for unit testing.
M._overlap_ratio = overlap_ratio
M._find_uncovered_rect = find_uncovered_rect
M._find_neighbor_in_dir = find_neighbor_in_dir
M._resolve_cur_box = resolve_cur_box
M._resolve_siblings = resolve_siblings
M._saved_boxes = saved_boxes

return M
