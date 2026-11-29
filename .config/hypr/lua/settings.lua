-- Core Hyprland settings migrated from configs/SystemSettings.conf and laptop device settings.

hl.config({
  dwindle = {
    preserve_split = true,
    smart_resizing = true,
    use_active_for_splits = true,
    smart_split = false,
    force_split = 2,
    default_split_ratio = 1.0,
    split_bias = 0,
    precise_mouse_move = false,
    special_scale_factor = 1.0,
  },
  master = {
    special_scale_factor = 1.0,
    new_status = "slave",
    new_on_top = false,
    new_on_active = "none",
    orientation = "left",
    mfact = 0.55,
    slave_count_for_center_master = 2,
    center_master_fallback = "left",
    smart_resizing = true,
    drop_at_cursor = true,
    always_keep_position = false,
  },
  scrolling = {
    column_width = 0.80,
    fullscreen_on_one_column = true,
    direction = "right",
    follow_focus = true,
  },
  general = {
    resize_on_border = true,
    layout = "dwindle",
  },
  input = {
    -- qwerty-fr (.config/xkb/symbols/us_qwerty-fr): US + French characters on AltGr.
    -- Right Alt becomes AltGr (Mod5), so it no longer triggers the ALT binds; Left Alt does.
    kb_layout = "us_qwerty-fr",
    kb_variant = "",
    kb_model = "",
    kb_options = "", -- caps:escape is set on the built-in keyboard only (device rule below)
    kb_rules = "",
    repeat_rate = 40,
    repeat_delay = 400,
    sensitivity = 0,
    numlock_by_default = true,
    left_handed = false,
    follow_mouse = 1,
    float_switch_override_focus = false,
    touchpad = {
      disable_while_typing = true,
      natural_scroll = true,
      clickfinger_behavior = false,
      middle_button_emulation = false,
      tap_to_click = true,
      drag_lock = false,
    },
    touchdevice = {
      enabled = true,
    },
    tablet = {
      transform = 0,
      left_handed = false,
    },
  },
  gestures = {
    workspace_swipe_distance = 300,
    workspace_swipe_touch = false,
    workspace_swipe_invert = true,
    workspace_swipe_min_speed_to_force = 30,
    workspace_swipe_cancel_ratio = 0.5,
    workspace_swipe_create_new = true,
    workspace_swipe_direction_lock = true,
    workspace_swipe_forever = false,
    workspace_swipe_use_r = false,
    close_max_timeout = 100,
  },
  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    vrr = 2,
    mouse_move_enables_dpms = true,
    key_press_enables_dpms = true,
    enable_swallow = false,
    swallow_regex = "^(kitty)$",
    focus_on_activate = true,
    initial_workspace_tracking = 0,
    middle_click_paste = false,
    enable_anr_dialog = true,
    anr_missed_pings = 15,
    allow_session_lock_restore = true,
    on_focus_under_fullscreen = 1,
  },
  binds = {
    workspace_back_and_forth = false,
    allow_workspace_cycles = true,
    pass_mouse_when_bound = false,
  },
  xwayland = {
    enabled = true,
    force_zero_scaling = true,
  },
  render = {
    direct_scanout = 2,
    new_render_scheduling = true,
  },
  cursor = {
    sync_gsettings_theme = true,
    no_hardware_cursors = 2,
    enable_hyprcursor = true,
    warp_on_change_workspace = 0,
    no_warps = true,
    no_break_fs_vrr = false,
    min_refresh_rate = 24,
    hotspot_padding = 1,
    inactive_timeout = 0,
    default_monitor = "",
    zoom_factor = 1.0,
    zoom_rigid = false,
    zoom_detached_camera = true,
    hide_on_key_press = true,
    hide_on_touch = false,
    hide_on_tablet = false,
    use_cpu_buffer = false,
  },
})

hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
hl.gesture({
  fingers = 4,
  direction = "up",
  action = function()
    hl.dispatch(hl.dsp.exec_cmd((os.getenv("HOME") or "~") .. "/.config/hypr/scripts/OverviewToggle.sh"))
  end,
})
hl.gesture({ fingers = 4, direction = "down", action = "float" })

-- Machine-specific: this is the Synaptics touchpad on a ThinkPad P14s Gen 5.
-- The rule is a no-op on any other machine; `hyprctl devices` lists yours.
hl.device({
  name = "syna8018:00-06cb:ce67-touchpad",
  enabled = true,
})

-- Caps Lock as Escape on the built-in keyboard only. External keyboards keep a real
-- Caps Lock (the Corne sends Caps Lock on a Shift double tap, and Esc on J+K).
hl.device({
  name = "at-translated-set-2-keyboard",
  kb_options = "caps:escape",
})
