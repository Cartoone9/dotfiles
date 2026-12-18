// Minimal client-only Mach IPC sender and AeroSpace event watcher for
// JankyBorders (git.felix.borders).
//
// Linking only libSystem avoids loading AppKit/CoreGraphics/SkyLight (~25 ms)
// on every focus change, cutting one-shot border color updates to ~2-3 ms.
// In --watch mode, a single tiny resident process subscribes directly to
// AeroSpace's Unix socket (`subscribe focus-changed`) and pushes active_color
// Mach messages in <1 ms with zero shell/CLI process spawns on workspace switches.
// Because this binary never starts a borders daemon, it cannot spawn a duplicate
// borders process during startup races.
//
// Build:
//   cc -O2 -Wall -Wextra -o ~/.local/bin/borders-msg macos/borders/borders-msg.c
//
// Usage:
//   borders-msg --ping
//   borders-msg --watch
//   borders-msg [--force] <arg1> [arg2 ...]

#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <pwd.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

extern kern_return_t bootstrap_look_up(mach_port_t bp,
                                       const char *service_name,
                                       mach_port_t *sp);

#define BS_NAME "git.felix.borders"
#define CACHE_PATH "/tmp/aerospace-border-color"
#define FS_DIR "/tmp/aerospace-fs"
#define NATIVE_FLOAT_DIR "/tmp/aerospace-native-float"
#define ACTIVE_PREFIX "active_color="

#define COLOR_NATIVE_FS "0x00000000"
#define COLOR_FLOATING  "0xff00ffff"
#define COLOR_FULLSCREEN "0xffae81ff"
#define COLOR_TILED     "0xfff92672"

struct mach_message {
  mach_msg_header_t header;
  mach_msg_size_t msgh_descriptor_count;
  mach_msg_ool_descriptor_t descriptor;
};

static mach_port_t lookup_borders_port(void) {
  mach_port_t bs_port = MACH_PORT_NULL;
  if (task_get_special_port(mach_task_self(),
                            TASK_BOOTSTRAP_PORT,
                            &bs_port) != KERN_SUCCESS) {
    return MACH_PORT_NULL;
  }

  mach_port_t port = MACH_PORT_NULL;
  if (bootstrap_look_up(bs_port, BS_NAME, &port) != KERN_SUCCESS) {
    return MACH_PORT_NULL;
  }
  return port;
}

static bool cache_matches(const char *color) {
  int fd = open(CACHE_PATH, O_RDONLY);
  if (fd < 0) return false;

  char buf[64];
  ssize_t n = read(fd, buf, sizeof(buf) - 1);
  close(fd);
  if (n <= 0) return false;

  while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r')) {
    n--;
  }
  buf[n] = '\0';
  return strcmp(buf, color) == 0;
}

static void cache_write(const char *color) {
  char tmp_path[128];
  snprintf(tmp_path, sizeof(tmp_path), "%s.%d", CACHE_PATH, (int)getpid());
  int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (fd < 0) return;

  size_t len = strlen(color);
  char line[64];
  if (len + 1 < sizeof(line)) {
    memcpy(line, color, len);
    line[len] = '\n';
    ssize_t written = write(fd, line, len + 1);
    close(fd);
    if (written == (ssize_t)(len + 1)) {
      rename(tmp_path, CACHE_PATH);
    } else {
      unlink(tmp_path);
    }
  } else {
    close(fd);
    unlink(tmp_path);
  }
}

static bool send_message(mach_port_t port, void *data, uint32_t len) {
  struct mach_message msg;
  memset(&msg, 0, sizeof(msg));

  msg.header.msgh_remote_port = port;
  msg.header.msgh_bits = MACH_MSGH_BITS_SET(
      MACH_MSG_TYPE_COPY_SEND & MACH_MSGH_BITS_REMOTE_MASK,
      0,
      0,
      MACH_MSGH_BITS_COMPLEX);
  msg.header.msgh_size = sizeof(msg);

  msg.msgh_descriptor_count = 1;
  msg.descriptor.address = data;
  msg.descriptor.size = len;
  msg.descriptor.copy = MACH_MSG_PHYSICAL_COPY;
  msg.descriptor.deallocate = 0;
  msg.descriptor.type = MACH_MSG_OOL_DESCRIPTOR;

  kern_return_t kr = mach_msg(&msg.header,
                              MACH_SEND_MSG | MACH_MSG_OPTION_NONE,
                              sizeof(msg),
                              0,
                              MACH_PORT_NULL,
                              MACH_MSG_TIMEOUT_NONE,
                              MACH_PORT_NULL);
  return kr == KERN_SUCCESS;
}

static bool send_active_color(const char *color, bool force) {
  if (!force && cache_matches(color)) {
    return true;
  }

  mach_port_t port = lookup_borders_port();
  if (!port) return false;

  char payload[64];
  int n = snprintf(payload, sizeof(payload) - 1, "%s%s", ACTIVE_PREFIX, color);
  if (n <= 0 || (size_t)n + 2 > sizeof(payload)) {
    mach_port_deallocate(mach_task_self(), port);
    return false;
  }
  payload[n] = '\0';
  payload[n + 1] = '\0';

  bool ok = send_message(port, payload, (uint32_t)(n + 2));
  mach_port_deallocate(mach_task_self(), port);
  if (ok) {
    cache_write(color);
  }
  return ok;
}

static bool read_exact(int fd, void *buf, size_t len) {
  uint8_t *p = (uint8_t *)buf;
  while (len > 0) {
    ssize_t n = read(fd, p, len);
    if (n <= 0) {
      if (n < 0 && errno == EINTR) continue;
      return false;
    }
    p += (size_t)n;
    len -= (size_t)n;
  }
  return true;
}

static bool write_exact(int fd, const void *buf, size_t len) {
  const uint8_t *p = (const uint8_t *)buf;
  while (len > 0) {
    ssize_t n = write(fd, p, len);
    if (n <= 0) {
      if (n < 0 && errno == EINTR) continue;
      return false;
    }
    p += (size_t)n;
    len -= (size_t)n;
  }
  return true;
}

static int connect_aerospace_socket(const char *sock_path) {
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return -1;

  struct sockaddr_un addr;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  if (strlen(sock_path) >= sizeof(addr.sun_path)) {
    close(fd);
    return -1;
  }
  strcpy(addr.sun_path, sock_path);

  if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
    close(fd);
    return -1;
  }

  uint32_t version = 1;
  uint32_t server_version = 0;
  if (!write_exact(fd, &version, sizeof(version))
      || !read_exact(fd, &server_version, sizeof(server_version))) {
    close(fd);
    return -1;
  }
  return fd;
}

static bool send_frame(int fd, const char *json) {
  uint32_t len = (uint32_t)strlen(json);
  return write_exact(fd, &len, sizeof(len)) && write_exact(fd, json, len);
}

static char *recv_frame(int fd, uint32_t *out_len) {
  uint32_t len = 0;
  if (!read_exact(fd, &len, sizeof(len)) || len == 0 || len > (1024 * 1024)) {
    return NULL;
  }
  char *buf = malloc((size_t)len + 1);
  if (!buf) return NULL;
  if (!read_exact(fd, buf, len)) {
    free(buf);
    return NULL;
  }
  buf[len] = '\0';
  if (out_len) *out_len = len;
  return buf;
}

static bool json_get_uint32(const char *json, const char *key, uint32_t *out) {
  char pattern[64];
  snprintf(pattern, sizeof(pattern), "\"%s\":", key);
  const char *p = strstr(json, pattern);
  if (!p) return false;
  p += strlen(pattern);
  while (*p == ' ' || *p == '\t') p++;
  if (*p < '0' || *p > '9') return false;
  char *end = NULL;
  unsigned long val = strtoul(p, &end, 10);
  if (end == p) return false;
  *out = (uint32_t)val;
  return true;
}

static bool json_get_string(const char *json,
                            const char *key,
                            char *out,
                            size_t out_size) {
  char pattern[64];
  snprintf(pattern, sizeof(pattern), "\"%s\":", key);
  const char *p = strstr(json, pattern);
  if (!p) return false;
  p += strlen(pattern);
  while (*p == ' ' || *p == '\t') p++;
  if (*p != '"') return false;
  p++;
  size_t i = 0;
  while (*p && *p != '"' && i + 1 < out_size) {
    if (*p == '\\' && p[1]) {
      p++;
      if (*p == 'n') out[i++] = '\n';
      else if (*p == 'r') out[i++] = '\r';
      else if (*p == 't') out[i++] = '\t';
      else out[i++] = *p;
      p++;
    } else {
      out[i++] = *p++;
    }
  }
  out[i] = '\0';
  return *p == '"';
}

static void sanitize_ws_key(const char *ws, char *out, size_t out_size) {
  size_t i = 0;
  for (; ws[i] && i + 1 < out_size; i++) {
    char c = ws[i];
    if ((c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c == '.' || c == '_' || c == '-') {
      out[i] = c;
    } else {
      out[i] = '_';
    }
  }
  out[i] = '\0';
}

static const char *predict_color(uint32_t wid, bool has_wid, const char *ws) {
  if (!has_wid) return COLOR_TILED;

  char path[256];
  char buf[128];

  // Check tracked floating windows first.
  snprintf(path, sizeof(path), "%s/%u", NATIVE_FLOAT_DIR, wid);
  int fd = open(path, O_RDONLY);
  if (fd >= 0) {
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n > 0) {
      buf[n] = '\0';
      if (strncmp(buf, "floating", 8) == 0) {
        return COLOR_FLOATING;
      }
    }
  }

  // Check per-workspace AeroSpace fullscreen state. Any non-floating window
  // focused on an active fullscreen workspace stays in full mode (including
  // Cmd+Tab / focus.sh / dwindle.sh transfers), and query_focused_color
  // corrects the color if fullscreen was exited.
  if (ws && ws[0]) {
    char ws_key[128];
    sanitize_ws_key(ws, ws_key, sizeof(ws_key));
    snprintf(path, sizeof(path), "%s/%s", FS_DIR, ws_key);
    fd = open(path, O_RDONLY);
    if (fd >= 0) {
      ssize_t n = read(fd, buf, sizeof(buf) - 1);
      close(fd);
      if (n > 0) {
        buf[n] = '\0';
        if (strncmp(buf, "active ", 7) == 0) {
          return COLOR_FULLSCREEN;
        }
      }
    }
  }

  return COLOR_TILED;
}

static const char *query_focused_color(const char *sock_path) {
  static const char *req =
      "{\"args\":[\"list-windows\",\"--focused\",\"--format\","
      "\"%{window-is-fullscreen}|%{window-layout}\"],"
      "\"stdin\":\"\",\"windowId\":null,\"workspace\":null}";

  int fd = connect_aerospace_socket(sock_path);
  if (fd < 0) return NULL;

  const char *result = NULL;
  if (send_frame(fd, req)) {
    char *resp = recv_frame(fd, NULL);
    if (resp) {
      uint32_t exit_code = 1;
      char out[128];
      if (json_get_uint32(resp, "exitCode", &exit_code)
          && exit_code == 0
          && json_get_string(resp, "stdout", out, sizeof(out))) {
        char *nl = strchr(out, '\n');
        if (nl) *nl = '\0';
        char *bar = strchr(out, '|');
        if (bar) {
          *bar = '\0';
          const char *is_fs = out;
          const char *layout = bar + 1;
          if (strcmp(layout, "macos_native_fullscreen") == 0) {
            result = COLOR_NATIVE_FS;
          } else if (strcmp(layout, "floating") == 0) {
            result = COLOR_FLOATING;
          } else if (strcmp(is_fs, "true") == 0) {
            result = COLOR_FULLSCREEN;
          } else {
            result = COLOR_TILED;
          }
        }
      }
      free(resp);
    }
  }
  close(fd);
  return result;
}

static int run_watch(void) {
  signal(SIGPIPE, SIG_IGN);

  const char *user = getenv("USER");
  if (!user || !user[0]) {
    struct passwd *pw = getpwuid(getuid());
    user = pw ? pw->pw_name : NULL;
  }
  if (!user || !user[0]) return 1;

  char sock_path[128];
  snprintf(sock_path, sizeof(sock_path), "/tmp/bobko.aerospace-%s.sock", user);

  static const char *sub_req =
      "{\"args\":[\"subscribe\",\"focus-changed\"],"
      "\"stdin\":\"\",\"windowId\":null,\"workspace\":null}";

  for (;;) {
    int fd = connect_aerospace_socket(sock_path);
    if (fd < 0) {
      usleep(500000);
      continue;
    }

    if (!send_frame(fd, sub_req)) {
      close(fd);
      usleep(500000);
      continue;
    }

    for (;;) {
      char *event = recv_frame(fd, NULL);
      if (!event) break;

      uint32_t wid = 0;
      bool has_wid = json_get_uint32(event, "windowId", &wid);
      char ws[128] = { 0 };
      json_get_string(event, "workspace", ws, sizeof(ws));
      free(event);

      // Fast path (<1 ms): immediately push predicted color from live state files.
      const char *predicted = predict_color(wid, has_wid, ws);
      send_active_color(predicted, false);

      // Authoritative confirm over Unix socket (handles newly floating or
      // macos_native_fullscreen windows without spawning any subprocesses).
      if (has_wid) {
        const char *actual = query_focused_color(sock_path);
        if (actual && strcmp(actual, predicted) != 0) {
          send_active_color(actual, false);
        }
      }
    }

    close(fd);
    usleep(500000);
  }
}

int main(int argc, char **argv) {
  if (argc < 2) return 2;

  if (argc == 2 && strcmp(argv[1], "--ping") == 0) {
    mach_port_t port = lookup_borders_port();
    if (!port) return 1;
    mach_port_deallocate(mach_task_self(), port);
    return 0;
  }

  if (argc == 2 && strcmp(argv[1], "--watch") == 0) {
    return run_watch();
  }

  bool force = false;
  int start = 1;
  if (strcmp(argv[1], "--force") == 0) {
    force = true;
    start = 2;
  }
  if (start >= argc) return 2;

  if (argc - start == 1
      && strncmp(argv[start], ACTIVE_PREFIX, strlen(ACTIVE_PREFIX)) == 0) {
    const char *color = argv[start] + strlen(ACTIVE_PREFIX);
    return send_active_color(color, force) ? 0 : 1;
  }

  mach_port_t port = lookup_borders_port();
  if (!port) return 1;

  size_t total = 1; // Extra trailing NUL terminates message_handler's loop.
  for (int i = start; i < argc; i++) {
    total += strlen(argv[i]) + 1;
  }

  char *payload = malloc(total);
  if (!payload) {
    mach_port_deallocate(mach_task_self(), port);
    return 1;
  }

  char *p = payload;
  for (int i = start; i < argc; i++) {
    size_t len = strlen(argv[i]) + 1;
    memcpy(p, argv[i], len);
    p += len;
  }
  *p = '\0';

  bool ok = send_message(port, payload, (uint32_t)total);
  free(payload);
  mach_port_deallocate(mach_task_self(), port);

  return ok ? 0 : 1;
}
