#!/bin/bash
# swlauncher for Mac: checks this Mac, downloads a pinned release of
# https://github.com/lazy-jubei/solidworks-maker-mac (LGPL-2.1-or-later), runs its installer and
# keeps a log. If something fails it prepares a report with sign-in details removed.
#
#   install.sh            download "SWLauncher", the app with the windows, and open it
#   install.sh engine     what that app runs (see Setup.swift)
#   install.sh terminal   install without the app, in this Terminal window
#   install.sh update     add newer fixes to an installed SOLIDWORKS
#   install.sh version    list the installed and the new version
#   install.sh check      only look at this Mac, change nothing
#   install.sh download   only download and unpack
#   install.sh latest     print the newest version on GitHub
#   install.sh replace-app PID   what the app's "Check for updates" runs: download the newest app, wait
#                         until the open one (PID) has quit, put the new one in place and open it
#   install.sh force-quit end a SOLIDWORKS that hangs, and everything that belongs to it
#   install.sh record     record a problem in SOLIDWORKS while it happens, and send it to your own GitHub account
#   install.sh report     prepare a report and open the page to paste it into
#
# Written for the bash 3.2 that macOS ships.
set -u

VERSION=0.6.2
KIT=v0.5.22
KIT_SHA=8b8923e36c8909c232f9384e4d9b5046b8745ccf7ee1231cee029a08c1197876
GLU_URL=https://archive.mesa3d.org/glu/glu-9.0.3.tar.xz
GLU_SHA=bd43fe12f374b1192eb15fe20e45ff456b9bc26ab57f0eee919f96ca0f8a330f
KIT_URL="https://github.com/lazy-jubei/solidworks-maker-mac/releases/download/$KIT/solidworks-maker-mac-$KIT.tar.gz"

ROOT="$HOME/SolidWorksMakerMac"
MINE="$HOME/Library/Application Support/swlauncher-mac"
LOG="$MINE/install.log"
REPORT="$MINE/report.txt"
APP="$HOME/Applications/SolidWorks.app"
SETUP="$HOME/Applications/SWLauncher.app"
# Its name up to 0.6.2. In the download it still has that name, because those versions look for it when they update.
OLD_SETUP="$HOME/Applications/SOLIDWORKS Setup.app"
RELEASES=https://github.com/andrewhughes86/swlauncher/releases/latest
RELEASE=$RELEASES/download
BUTTON="$HOME/Desktop/Send SOLIDWORKS Report.command"
VOLUME=/Volumes/SWWine
# Test versions, only for a Mac where this file exists: it names a branch on GitHub. "Check for updates" then takes the
# app from there and builds it on this Mac, until the branch has no mac/test-version any more.
CHANNEL="$MINE/channel"
SOURCE=https://raw.githubusercontent.com/andrewhughes86/swlauncher
FIXED="$ROOT/.swlauncher-fixes-9" # made when the fixes below are built in; Setup.swift looks for it
FIREFOX=
for app in "/Applications/Firefox.app" "$HOME/Applications/Firefox.app"; do
    if [ -z "$FIREFOX" ] && [ -x "$app/Contents/MacOS/firefox" ]; then FIREFOX="$app"; fi
done

say() { printf '%s\n' "$*"; }
stop() { printf '\nStopped: %s\n' "$*" >&2; exit 1; }

ask() { # ask QUESTION: Return continues, anything else stops
    [ "${SWL_YES:-0}" = 1 ] && return 0
    local reply
    printf '%s ' "$1"
    read -r reply </dev/tty || return 1
    [ -z "$reply" ]
}

plist_version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist" 2>/dev/null; }

setup_version() { plist_version "$SETUP" || plist_version "$OLD_SETUP" || say 'not installed'; }

remove_old_setup() { # the app under its old name, once the new one is in place
    [ -d "$SETUP" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$OLD_SETUP/Contents/Info.plist" 2>/dev/null)" = io.github.swlauncher.Setup ] || return 0
    rm -rf "$OLD_SETUP"
}

# The version whose fixes are built into Wine. The first ones did not write their number down.
fixes_version() {
    if [ -s "$FIXED" ]; then cat "$FIXED"
    elif [ -s "$ROOT/.swlauncher-fixes-6" ]; then cat "$ROOT/.swlauncher-fixes-6"
    elif [ -s "$ROOT/.swlauncher-fixes-5" ]; then cat "$ROOT/.swlauncher-fixes-5"
    elif [ -s "$ROOT/.swlauncher-fixes-4" ]; then cat "$ROOT/.swlauncher-fixes-4"
    elif [ -s "$ROOT/.swlauncher-fixes-3" ]; then cat "$ROOT/.swlauncher-fixes-3"
    elif [ -s "$ROOT/.swlauncher-fixes-2" ]; then cat "$ROOT/.swlauncher-fixes-2"
    elif [ -f "$ROOT/.swlauncher-fixes-2" ]; then say 0.5.0
    elif [ -f "$ROOT/.swlauncher-scroll" ]; then say 0.4.0
    elif [ -f "$ROOT/.swlauncher" ]; then say 'none'
    else say 'not installed'; fi
}

versions() { # versions [NEW]: NEW is the version of the app that was downloaded
    # The fixes in Wine only change when FIXED gets a new name; until then the installed ones are current.
    local fixes="$VERSION"
    [ ! -f "$FIXED" ] || fixes="$(fixes_version)"
    say ''
    printf '%-20s %-16s %s\n' '' Installed New \
        'SWLauncher' "$(setup_version)" "${1:-$VERSION}" \
        'Fixes for Wine' "$(fixes_version)" "$fixes"
    say ''
}

free_gb() { df -k "$HOME" | awk 'NR==2 {print int($4 / 1048576)}'; }
firefox_version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$FIREFOX/Contents/Info.plist"; }
has_rosetta() { arch -x86_64 /usr/bin/true 2>/dev/null; }

check() {
    [ "$(uname -s)" = Darwin ] || stop 'this script is for macOS. On Linux, use the package from the Releases page.'
    [ "$(id -u)" != 0 ] || stop 'run this without sudo. It asks for your password when it needs it.'
    local macos memory free
    macos="$(sw_vers -productVersion)"
    memory=$(( $(sysctl -n hw.memsize) / 1073741824 ))
    free="$(free_gb)"
    say "Mac:     $(sysctl -n machdep.cpu.brand_string), macOS $macos"
    say "Memory:  $memory GB"
    say "Free:    $free GB"
    if has_rosetta; then say 'Rosetta: installed'; else say 'Rosetta: not installed yet (the installer adds it)'; fi
    if [ -n "$FIREFOX" ]; then say "Firefox: $(firefox_version)"; else say 'Firefox: not found'; fi
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || say 'Note: this is an Intel Mac. This script has only been checked on Apple Silicon.'
    [ "${macos%%.*}" -ge 15 ] || stop "macOS 15 or newer is needed for the 3D graphics. This Mac has $macos."
    [ "$memory" -ge 16 ] || say 'Note: less than 16 GB of memory. Close other programs, and expect only small parts to work.'
    if [ "$free" -lt "${SWL_MIN_FREE:-80}" ]; then
        stop "at least 80 GB of free disk space is needed, and this Mac has $free GB."
    fi
    [ -n "$FIREFOX" ] || stop 'Firefox is needed. Get it from https://www.mozilla.org/firefox/, drag it into Applications, then run this again.'
}

download() {
    if [ -e "$ROOT" ]; then
        [ -f "$ROOT/.swlauncher" ] || stop "$ROOT already exists and this script did not make it. Move it away first."
        [ "$(cat "$ROOT/.swlauncher")" = "$KIT" ] || stop "$ROOT holds another version ($(cat "$ROOT/.swlauncher")). Send a report before changing it."
        add_fixes
        return 0
    fi
    local work
    work="$(mktemp -d /private/tmp/swlauncher.XXXXXX)" || stop 'could not make a temporary folder.'
    say "Downloading solidworks-maker-mac $KIT"
    if ! curl --proto '=https' -fsSL --retry 3 -o "$work/kit.tar.gz" "$KIT_URL"; then
        rm -rf "$work"; stop 'the download failed. Check the internet connection and run this again.'
    fi
    if ! printf '%s  %s\n' "$KIT_SHA" "$work/kit.tar.gz" | shasum -a 256 -c - >/dev/null 2>&1; then
        rm -rf "$work"; stop 'the download is not the file that was checked, so it was deleted.'
    fi
    if ! tar -xzf "$work/kit.tar.gz" -C "$work" || [ ! -f "$work/solidworks-maker-mac-$KIT/setup.sh" ]; then
        rm -rf "$work"; stop 'the download could not be unpacked.'
    fi
    say "$KIT" > "$work/solidworks-maker-mac-$KIT/.swlauncher"
    mv "$work/solidworks-maker-mac-$KIT" "$ROOT" || stop "could not create $ROOT."
    rm -rf "$work"
    add_fixes
}

# The kit builds Wine on this Mac. Give it some more patches. Without the first, the panels of .NET add-ins show
# stripes while they scroll. The kit has the same fix, but only for the System Options window.
add_fixes() {
    local build="$ROOT/scripts/build-mac-gdi.sh" buttons="$ROOT/scripts/build-button-capture.sh"
    cat > "$ROOT/scripts/patches/swlauncher-scroll.patch" <<'PATCH' || stop 'could not add the scrolling fix.'
--- a/dlls/win32u/dce.c
+++ b/dlls/win32u/dce.c
@@ -705,6 +705,32 @@ static BOOL begin_solidworks_options_scroll( HWND hwnd )
                                         __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE );
 }
 
+/* Panels of .NET add-ins scroll their child windows too, and leave the uncovered strip to
+ * WM_PAINT. That waits behind a trackpad's stream of wheel messages, while unfinished frames
+ * reach the screen as stripes. Paint the strip before showing the new position. */
+static BOOL is_swlauncher_scroll( HWND hwnd )
+{
+    static const WCHAR class_prefix[] = u"WindowsForms10.";
+    const WCHAR *image = RtlGetCurrentPeb()->ProcessParameters->ImagePathName.Buffer;
+    const WCHAR *basename;
+    WCHAR buffer[ARRAY_SIZE(class_prefix)];
+    UNICODE_STRING name = { .Buffer = buffer, .MaximumLength = sizeof(buffer) };
+
+    if (!image) return FALSE;
+    basename = wcsrchr( image, '\\' );
+    if (wcsicmp( basename ? basename + 1 : image, u"sldworks.exe" )) return FALSE;
+    return NtUserGetClassName( hwnd, FALSE, &name ) == ARRAY_SIZE(buffer) - 1 &&
+           !memcmp( buffer, class_prefix, sizeof(buffer) - sizeof(WCHAR) );
+}
+
+static BOOL hold_swlauncher_scroll( HWND hwnd )
+{
+    HWND root = NtUserGetAncestor( hwnd, GA_ROOT ), idle = 0;
+
+    return root && __atomic_compare_exchange_n( &solidworks_options_scroll_root, &idle, root, FALSE,
+                                                __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE );
+}
+
 void window_surface_flush( struct window_surface *surface )
 {
     char color_buf[FIELD_OFFSET( BITMAPINFO, bmiColors[256] )];
@@ -2255,6 +2281,7 @@ INT WINAPI NtUserScrollWindowEx( HWND hwnd, INT dx, INT dy, const RECT *rect,
 {
     BOOL update = update_rect || update_rgn || flags & (SW_INVALIDATE | SW_ERASE);
     BOOL own_rgn = TRUE, move_caret = FALSE, options_scroll = FALSE;
+    BOOL panel_scroll = FALSE, panel_held = FALSE;
     HRGN temp_rgn, winupd_rgn = 0;
     INT retval = NULLREGION;
     HWND caret_hwnd = NULL;
@@ -2295,6 +2322,9 @@ INT WINAPI NtUserScrollWindowEx( HWND hwnd, INT dx, INT dy, const RECT *rect,
 
         if (!dx && dy && (flags & SW_SCROLLCHILDREN) && (flags & SW_INVALIDATE))
             options_scroll = begin_solidworks_options_scroll( hwnd );
+        if (!options_scroll && (flags & SW_SCROLLCHILDREN) && (flags & SW_INVALIDATE) &&
+            (panel_scroll = is_swlauncher_scroll( hwnd )))
+            panel_held = hold_swlauncher_scroll( hwnd );
 
         caret_hwnd = fix_caret( hwnd, &rc, dx, dy, flags, &move_caret, &new_caret_pos );
         if (caret_hwnd) NtUserHideCaret( caret_hwnd );
@@ -2399,6 +2429,16 @@ INT WINAPI NtUserScrollWindowEx( HWND hwnd, INT dx, INT dy, const RECT *rect,
     if (caret_hwnd) NtUserShowCaret( caret_hwnd );
     if (own_rgn && update_rgn) NtGdiDeleteObjectApp( update_rgn );
 
+    if (panel_scroll)
+    {
+        NtUserRedrawWindow( hwnd, NULL, 0, RDW_ALLCHILDREN | RDW_UPDATENOW );
+        if (panel_held)
+        {
+            __atomic_store_n( &solidworks_options_scroll_root, 0, __ATOMIC_RELEASE );
+            flush_window_surfaces( FALSE );
+        }
+    }
+
     if (options_scroll)
     {
         NtUserRedrawWindow( hwnd, NULL, 0, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_UPDATENOW );
PATCH
    # SOLIDWORKS takes a swipe on the trackpad for dozens of wheel clicks. Setup.swift sets the speed.
    cat > "$ROOT/scripts/patches/swlauncher-trackpad.patch" <<'PATCH' || stop 'could not add the trackpad fix.'
--- a/dlls/winemac.drv/cocoa_app.m
+++ b/dlls/winemac.drv/cocoa_app.m
@@ -1621,6 +1621,35 @@ static NSString* WineLocalizedString(unsigned int stringID)
         forceNextMouseMoveAbsolute = TRUE;
     }
 
+    /* SOLIDWORKS zooms with the wheel. A swipe on a trackpad is worth dozens of wheel clicks and goes
+       on after the fingers are gone. Turn it into a few whole clicks and leave out the glide. The
+       speed is a percentage in a file, read again for every swipe; 0 leaves the scrolling alone. */
+    static void swlauncher_trackpad(NSEvent* theEvent, double* x, double* y)
+    {
+        static double accumX, accumY, speed = -1;
+        static NSTimeInterval last;
+        NSTimeInterval now = [theEvent timestamp];
+        BOOL paused = now - last > 1;
+
+        last = now;
+        if (speed < 0 || paused || [theEvent phase] == NSEventPhaseBegan)
+        {
+            NSString* path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/swlauncher-mac/trackpad"];
+            NSString* text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
+            speed = text ? MIN(MAX([text intValue], 0), 100) / 100.0 : 0.25;
+        }
+        if (!speed) return;
+        if ([theEvent momentumPhase] != NSEventPhaseNone) *x = *y = 0;
+        if (paused || accumX * *x < 0) accumX = 0;
+        if (paused || accumY * *y < 0) accumY = 0;
+        accumX += *x * speed;
+        accumY += *y * speed;
+        *x = 120 * trunc(accumX / 120);
+        *y = 120 * trunc(accumY / 120);
+        accumX -= *x;
+        accumY -= *y;
+    }
+
     - (void) handleScrollWheel:(NSEvent*)theEvent
     {
         WineWindow* window;
@@ -1700,6 +1729,9 @@ static NSString* WineLocalizedString(unsigned int stringID)
                 x *= 6;
                 y *= 6;
 
+                if (continuous && macdrv_solidworks_process)
+                    swlauncher_trackpad(theEvent, &x, &y);
+
                 if (use_precise_scrolling)
                 {
                     event->mouse_scroll.x_scroll = x;
--- a/dlls/winemac.drv/macdrv_cocoa.h
+++ b/dlls/winemac.drv/macdrv_cocoa.h
@@ -124,6 +124,7 @@ extern bool allow_immovable_windows;
 extern bool use_confinement_cursor_clipping;
 extern bool cursor_clipping_locks_windows;
 extern bool use_precise_scrolling;
+extern int macdrv_solidworks_process;
 extern int gl_surface_mode;
 extern CFDictionaryRef localized_strings;
 extern bool retina_enabled;  /* Whether Retina mode is enabled via registry setting. */
PATCH
    # Without this, File > Open in SOLIDWORKS says "Invalid parameter." and the chosen file does not open.
    cat > "$ROOT/scripts/patches/swlauncher-open.patch" <<'PATCH' || stop 'could not add the fix for opening files.'
--- a/dlls/comdlg32/itemdlg.c
+++ b/dlls/comdlg32/itemdlg.c
@@ -2620,12 +2620,19 @@
     This->native_name = This->set_filename ? wcsdup(This->set_filename) : NULL;
 
     ctrl_container_reparent(This, This->dlg_hwnd);
+
+    /* Report the first type before the folder. SOLIDWORKS adds a type of its own to the list when the
+     * folder appears, and removes it when the type changes. In the other order it removes the selected
+     * type, fails on its missing text, and never gets the file. */
+    if(This->filterspec_count && This->dlg_type == ITEMDLG_TYPE_OPEN)
+        events_OnTypeChange(This);
+
     init_explorerbrowser(This);
     init_toolbar(This, hwnd);
     update_control_text(This);
     update_layout(This);
 
-    if(This->filterspec_count)
+    if(This->filterspec_count && This->dlg_type != ITEMDLG_TYPE_OPEN)
         events_OnTypeChange(This);
 
     if ((hitem = GetDlgItem(This->dlg_hwnd, IDC_FILENAME)))
PATCH
    cat > "$ROOT/scripts/patches/swlauncher-network.patch" <<'PATCH' || stop 'could not add the network fix.'
--- a/dlls/wbemprox/builtin.c
+++ b/dlls/wbemprox/builtin.c
@@ -3485,7 +3485,10 @@ static enum fill_status fill_networkadapterconfig( struct table *table, const st
         rec->index                = aa->IfIndex;
         rec->ipaddress            = get_ipaddress( aa->FirstUnicastAddress );
         rec->ipconnectionmetric   = 20;
-        rec->ipenabled            = -1;
+        /* Only adapters in use, as on Windows. macOS has many interfaces without an address or a hardware
+         * address, and SOLIDWORKS repeats forever at the first one that says it is enabled but has none. */
+        rec->ipenabled            = (aa->OperStatus == IfOperStatusUp && aa->FirstUnicastAddress &&
+                                     aa->PhysicalAddressLength == 6) ? -1 : 0;
         rec->ipsubnet             = get_ipsubnet( aa->FirstUnicastAddress );
         rec->mac_address          = get_mac_address( aa->PhysicalAddress, aa->PhysicalAddressLength );
         rec->settingid            = get_settingid( rec->index );
PATCH
    # Turning a part: SOLIDWORKS asks for the neighbours of every window, and for the network, at each picture.
    cat > "$ROOT/scripts/patches/swlauncher-windows.patch" <<'PATCH' || stop 'could not add the fix for the window lookups.'
--- a/dlls/win32u/hook.c
+++ b/dlls/win32u/hook.c
@@ -58,6 +58,8 @@
     return hook_names[id - WH_MINHOOK];
 }
 
+static LONG swlauncher_hook_changes;
+
 BOOL is_hooked( INT id )
 {
     struct object_lock lock = OBJECT_LOCK_INIT;
@@ -136,6 +138,7 @@
         }
     }
     SERVER_END_REQ;
+    InterlockedIncrement( &swlauncher_hook_changes );
 
     TRACE( "%s %p %x -> %p\n", debugstr_hook_id(id), proc, tid, handle );
     return handle;
@@ -155,6 +158,7 @@
         status = wine_server_call_err( req );
     }
     SERVER_END_REQ;
+    InterlockedIncrement( &swlauncher_hook_changes );
     if (status == STATUS_INVALID_HANDLE) RtlSetLastWin32Error( ERROR_INVALID_HOOK_HANDLE );
     return !status;
 }
@@ -176,6 +180,7 @@
         status = wine_server_call_err( req );
     }
     SERVER_END_REQ;
+    InterlockedIncrement( &swlauncher_hook_changes );
     if (status == STATUS_INVALID_HANDLE) RtlSetLastWin32Error( ERROR_INVALID_HOOK_HANDLE );
     return !status;
 }
@@ -356,6 +361,217 @@
     return ret;
 }
 
+/* SOLIDWORKS has hooks that see every message that a window receives. Each message then takes three or more
+ * questions to the server: for the first hook, for each next one, and to say that it is done. Remember the
+ * chain of each thread. It is good until this process changes a hook, the number of hooks changes, or
+ * 100 ms have passed. */
+#define SWLAUNCHER_CHAIN_TIME 100
+
+struct swlauncher_chain
+{
+    BOOL  valid;
+    LONG  changes;
+    int   hooks;                /* the server's count */
+    DWORD time;
+    unsigned int count;
+    struct
+    {
+        HHOOK handle;
+        void *proc;
+        BOOL  unicode;
+        WCHAR module[MAX_PATH];
+    } hook[6];
+};
+
+static struct swlauncher_thread
+{
+    LONG tid;
+    struct swlauncher_chain chains[2];  /* WH_CALLWNDPROC, WH_CALLWNDPROCRET */
+} swlauncher_threads[16];
+
+/* the slot of this thread; only the thread itself uses it */
+static struct swlauncher_thread *get_swlauncher_thread(void)
+{
+    LONG tid = GetCurrentThreadId();
+    unsigned int i;
+
+    if (!is_swlauncher_tree_process()) return NULL;
+    for (i = 0; i < ARRAY_SIZE(swlauncher_threads); i++)
+        if (ReadNoFence( &swlauncher_threads[i].tid ) == tid) return &swlauncher_threads[i];
+    for (i = 0; i < ARRAY_SIZE(swlauncher_threads); i++)
+        if (!InterlockedCompareExchange( &swlauncher_threads[i].tid, tid, 0 )) return &swlauncher_threads[i];
+    return NULL;
+}
+
+static int get_hooks_count( INT id )
+{
+    struct object_lock lock = OBJECT_LOCK_INIT;
+    const queue_shm_t *queue_shm;
+    int ret = -1;
+    UINT status;
+
+    while ((status = get_shared_queue( &lock, &queue_shm )) == STATUS_PENDING)
+        ret = queue_shm->hooks_count[id - WH_MINHOOK];
+    return status ? -1 : ret;
+}
+
+static BOOL is_swlauncher_chain_valid( const struct swlauncher_chain *chain, INT id )
+{
+    return chain->valid && chain->changes == ReadAcquire( &swlauncher_hook_changes ) &&
+           NtGetTickCount() - chain->time < SWLAUNCHER_CHAIN_TIME && chain->hooks == get_hooks_count( id );
+}
+
+static void read_swlauncher_chain( struct swlauncher_chain *chain, INT id )
+{
+    HHOOK handle = 0;
+    BOOL ok, first = TRUE;
+
+    chain->valid = FALSE;
+    chain->changes = ReadAcquire( &swlauncher_hook_changes );
+    chain->hooks = get_hooks_count( id );
+    chain->time = NtGetTickCount();
+    chain->count = 0;
+    if (chain->hooks <= 0) return;
+
+    for (;;)
+    {
+        WCHAR module[MAX_PATH];
+        void *proc = NULL;
+        HHOOK next = 0;
+        BOOL unicode = FALSE;
+        DWORD tid = 0;
+
+        if (first)
+        {
+            SERVER_START_REQ( start_hook_chain )
+            {
+                req->id = id;
+                req->event = EVENT_MIN;
+                wine_server_set_reply( req, module, sizeof(module) - sizeof(WCHAR) );
+                if ((ok = !wine_server_call( req )))
+                {
+                    module[wine_server_reply_size(req) / sizeof(WCHAR)] = 0;
+                    next    = wine_server_ptr_handle( reply->handle );
+                    tid     = reply->tid;
+                    proc    = wine_server_get_ptr( reply->proc );
+                    unicode = reply->unicode;
+                }
+            }
+            SERVER_END_REQ;
+            if (!ok || !next) return;
+            first = FALSE;
+        }
+        else
+        {
+            SERVER_START_REQ( get_hook_info )
+            {
+                req->handle = wine_server_user_handle( handle );
+                req->get_next = 1;
+                req->event = EVENT_MIN;
+                wine_server_set_reply( req, module, sizeof(module) - sizeof(WCHAR) );
+                if ((ok = !wine_server_call( req )))
+                {
+                    module[wine_server_reply_size(req) / sizeof(WCHAR)] = 0;
+                    next    = wine_server_ptr_handle( reply->handle );
+                    tid     = reply->tid;
+                    proc    = wine_server_get_ptr( reply->proc );
+                    unicode = reply->unicode;
+                }
+            }
+            SERVER_END_REQ;
+            if (!ok || !next) break;
+        }
+        if (tid || !proc || chain->count == ARRAY_SIZE(chain->hook))
+        {
+            ok = FALSE;
+            break;
+        }
+        chain->hook[chain->count].handle  = handle = next;
+        chain->hook[chain->count].proc    = proc;
+        chain->hook[chain->count].unicode = unicode;
+        wcscpy( chain->hook[chain->count].module, module );
+        chain->count++;
+    }
+
+    SERVER_START_REQ( finish_hook_chain )
+    {
+        req->id = id;
+        wine_server_call( req );
+    }
+    SERVER_END_REQ;
+
+    chain->valid = ok && chain->changes == ReadAcquire( &swlauncher_hook_changes ) &&
+                   chain->hooks == get_hooks_count( id );
+}
+
+static void use_swlauncher_hook( const struct swlauncher_chain *chain, unsigned int i,
+                                 struct win_hook_params *info, WCHAR *module )
+{
+    info->handle       = chain->hook[i].handle;
+    info->proc         = chain->hook[i].proc;
+    info->next_unicode = chain->hook[i].unicode;
+    wcscpy( module, chain->hook[i].module );
+}
+
+/* returns FALSE if the server has to be asked */
+static BOOL get_swlauncher_first_hook( INT id, struct win_hook_params *info, WCHAR *module )
+{
+    struct swlauncher_thread *thread;
+    struct swlauncher_chain *chain;
+
+    if (id != WH_CALLWNDPROC && id != WH_CALLWNDPROCRET) return FALSE;
+    if (!(thread = get_swlauncher_thread())) return FALSE;
+    chain = &thread->chains[id == WH_CALLWNDPROCRET];
+    if (!is_swlauncher_chain_valid( chain, id )) read_swlauncher_chain( chain, id );
+    if (!chain->valid || !chain->count) return FALSE;
+    use_swlauncher_hook( chain, 0, info, module );
+    return TRUE;
+}
+
+/* the same for the hook after this one; the procedure is 0 if there is none */
+static BOOL get_swlauncher_next_hook( HHOOK handle, struct win_hook_params *info, WCHAR *module )
+{
+    struct swlauncher_thread *thread;
+    struct swlauncher_chain *chain;
+    unsigned int i, j;
+    BOOL usable;
+
+    if (!handle || !(thread = get_swlauncher_thread())) return FALSE;
+    for (i = 0; i < ARRAY_SIZE(thread->chains); i++)
+    {
+        chain = &thread->chains[i];
+        for (j = 0; j < chain->count; j++) if (chain->hook[j].handle == handle) break;
+        if (j == chain->count) continue;
+
+        info->id = i ? WH_CALLWNDPROCRET : WH_CALLWNDPROC;
+        module[0] = 0;
+        if (is_swlauncher_chain_valid( chain, info->id ))
+        {
+            if (++j < chain->count) use_swlauncher_hook( chain, j, info, module );
+            return TRUE;
+        }
+        /* A hook was added or removed after this chain began, maybe this one. The server only knows what
+         * comes after a hook that still exists, so look for the next one that does. */
+        for (; j < chain->count; j++)
+        {
+            SERVER_START_REQ( get_hook_info )
+            {
+                req->handle = wine_server_user_handle( chain->hook[j].handle );
+                req->get_next = 0;
+                req->event = EVENT_MIN;
+                usable = !wine_server_call( req ) && reply->proc;
+            }
+            SERVER_END_REQ;
+            if (!usable) continue;
+            if (chain->hook[j].handle == handle) return FALSE;
+            use_swlauncher_hook( chain, j, info, module );
+            return TRUE;
+        }
+        return TRUE;
+    }
+    return FALSE;
+}
+
 /***********************************************************************
  *	     NtUserCallNextHookEx (win32u.@)
  */
@@ -367,6 +583,7 @@
 
     memset( &info, 0, sizeof(info) );
 
+    if (!get_swlauncher_next_hook( thread_info->hook, &info, module ))
     SERVER_START_REQ( get_hook_info )
     {
         req->handle = wine_server_user_handle( thread_info->hook );
@@ -445,6 +662,14 @@
     info.prev_unicode = TRUE;
     info.id = id;
 
+    if (get_swlauncher_first_hook( id, &info, module ))
+    {
+        info.code   = code;
+        info.wparam = wparam;
+        info.lparam = lparam;
+        return call_hook( &info, module, lparam_size, message_size, ansi );
+    }
+
     SERVER_START_REQ( start_hook_chain )
     {
         req->id = info.id;
--- a/dlls/win32u/message.c
+++ b/dlls/win32u/message.c
@@ -3023,6 +3023,7 @@
             else buffer_size = reply->total;
         }
         SERVER_END_REQ;
+        if (!res) swlauncher_tree_changed();
 
         if (res)
         {
@@ -3818,6 +3819,7 @@
         reply_size = wine_server_reply_size( reply );
     }
     SERVER_END_REQ;
+    swlauncher_tree_changed();
     if (!status && reply_size)
         unpack_reply( info->hwnd, info->msg, info->wparam, info->lparam, reply_data, reply_size );
 
--- a/dlls/win32u/win32u_private.h
+++ b/dlls/win32u/win32u_private.h
@@ -288,6 +288,8 @@
 extern UINT get_window_dpi_awareness_context( HWND hwnd );
 extern MINMAXINFO get_min_max_info( HWND hwnd );
 extern HWND get_window_relative( HWND hwnd, UINT rel );
+extern void swlauncher_tree_changed(void);
+extern BOOL is_swlauncher_tree_process(void);
 extern DWORD get_window_thread( HWND hwnd, DWORD *process );
 extern HWND is_current_process_window( HWND hwnd );
 extern HWND is_current_thread_window( HWND hwnd );
--- a/dlls/win32u/window.c
+++ b/dlls/win32u/window.c
@@ -767,6 +767,7 @@
     }
     SERVER_END_REQ;
     release_win_ptr( win );
+    swlauncher_tree_changed();
     if (!ret) return 0;
 
     if (old_foreign_surface)
@@ -806,6 +807,163 @@
 }
 
 /* see GetWindow */
+/* SOLIDWORKS walks through all of its windows, about 800, whenever it is idle and after every picture it
+ * draws, and asks the server twice for each one. Read the tree below a top-level window once instead. It is
+ * good for 5 ms, and only until this process moves a window in the tree or receives a message, so changes by
+ * other processes are seen as soon as this one could know about them. */
+#define SWLAUNCHER_TREE_TIME 5000000
+
+struct swlauncher_node
+{
+    unsigned int serial;                /* snapshot that this belongs to */
+    HWND         hwnd, next, prev, child, last;
+};
+
+static struct swlauncher_node swlauncher_nodes[MAX_USER_HANDLES];
+static pthread_mutex_t swlauncher_tree_lock = PTHREAD_MUTEX_INITIALIZER;
+static LONG swlauncher_tree_changes;
+
+void swlauncher_tree_changed(void)
+{
+    InterlockedIncrement( &swlauncher_tree_changes );
+}
+
+BOOL is_swlauncher_tree_process(void)
+{
+    static int wanted = -1;
+
+    if (wanted == -1)
+    {
+        const WCHAR *image = RtlGetCurrentPeb()->ProcessParameters->ImagePathName.Buffer;
+        const WCHAR *basename = image ? wcsrchr( image, '\\' ) : NULL;
+        wanted = image && !wcsicmp( basename ? basename + 1 : image, u"sldworks.exe" );
+    }
+    return wanted;
+}
+
+static struct swlauncher_node *get_swlauncher_node( HWND hwnd, unsigned int serial )
+{
+    WORD index = USER_HANDLE_TO_INDEX( hwnd );
+
+    if (index >= MAX_USER_HANDLES || swlauncher_nodes[index].serial != serial ||
+        swlauncher_nodes[index].hwnd != hwnd) return NULL;
+    return &swlauncher_nodes[index];
+}
+
+/* the lock must be held; the list has parents before their children, and siblings in their order */
+static BOOL read_swlauncher_tree( HWND root, unsigned int serial )
+{
+    static HWND list[4096];
+    struct swlauncher_node *node, *parent;
+    ULONG i, size;
+    WND *win;
+
+    if (NtUserBuildHwndList( 0, root, TRUE, TRUE, 0, ARRAY_SIZE(list), list, &size )) return FALSE;
+
+    node = &swlauncher_nodes[USER_HANDLE_TO_INDEX( root )];
+    memset( node, 0, sizeof(*node) );
+    node->hwnd = root;
+    node->serial = serial;
+
+    for (i = 0; i + 1 < size; i++)
+    {
+        HWND hwnd = list[i], parent_hwnd = 0;
+
+        if (USER_HANDLE_TO_INDEX( hwnd ) >= MAX_USER_HANDLES) return FALSE;
+        if (!(win = get_win_ptr( hwnd )) || win == WND_DESKTOP) return FALSE;
+        if (win != WND_OTHER_PROCESS)
+        {
+            parent_hwnd = win->parent;
+            release_win_ptr( win );
+        }
+        else parent_hwnd = NtUserGetAncestor( hwnd, GA_PARENT );
+
+        if (!(parent = get_swlauncher_node( parent_hwnd, serial ))) return FALSE;
+        node = &swlauncher_nodes[USER_HANDLE_TO_INDEX( hwnd )];
+        memset( node, 0, sizeof(*node) );
+        node->hwnd = hwnd;
+        node->prev = parent->last;
+        node->serial = serial;
+        if (!parent->last) parent->child = hwnd;
+        else get_swlauncher_node( parent->last, serial )->next = hwnd;
+        parent->last = hwnd;
+    }
+    return TRUE;
+}
+
+/* returns FALSE if the server has to be asked */
+static BOOL get_swlauncher_relative( HWND hwnd, UINT rel, HWND *ret )
+{
+    static unsigned int serial, asked, answered;
+    static LONG changes;
+    static ULONGLONG expires;
+    static BOOL valid;
+    struct swlauncher_node *node;
+    struct timespec now;
+    ULONGLONG time;
+    BOOL found = FALSE;
+    LONG current;
+    HWND root;
+
+    if (rel != GW_HWNDNEXT && rel != GW_HWNDPREV && rel != GW_CHILD) return FALSE;
+    if (!is_swlauncher_tree_process()) return FALSE;
+    if (pthread_mutex_trylock( &swlauncher_tree_lock )) return FALSE;
+
+    clock_gettime( CLOCK_MONOTONIC, &now );
+    time = now.tv_sec * (ULONGLONG)1000000000 + now.tv_nsec;
+    current = ReadAcquire( &swlauncher_tree_changes );
+
+    if (current != changes)
+    {
+        changes = current;
+        valid = FALSE;
+        asked = 0;
+    }
+    else if (time >= expires)
+    {
+        /* go on at once if the last one was worth it */
+        if (valid) asked = answered >= 16 ? 8 : 0;
+        valid = FALSE;
+    }
+
+    if (!valid || !get_swlauncher_node( hwnd, serial ))
+    {
+        /* a single question is quicker without this */
+        if (++asked <= 8) goto done;
+        asked = 0;
+        valid = FALSE;
+        if (!(root = NtUserGetAncestor( hwnd, GA_ROOT )) || root == get_desktop_window()) goto done;
+        if (USER_HANDLE_TO_INDEX( root ) >= MAX_USER_HANDLES) goto done;
+        if (!++serial) ++serial;
+        if (!read_swlauncher_tree( root, serial )) goto done;
+        if (ReadAcquire( &swlauncher_tree_changes ) != current) goto done;
+        answered = 0;
+        expires = time + SWLAUNCHER_TREE_TIME;
+        valid = TRUE;
+    }
+
+    if (!(node = get_swlauncher_node( hwnd, serial ))) goto done;
+    /* the siblings of a top-level window belong to everyone */
+    if (rel != GW_CHILD && !node->prev && !node->next)
+    {
+        WND *win = get_win_ptr( hwnd );
+        HWND parent = 0;
+        if (win && win != WND_DESKTOP && win != WND_OTHER_PROCESS)
+        {
+            parent = win->parent;
+            release_win_ptr( win );
+        }
+        if (!parent || !get_swlauncher_node( parent, serial )) goto done;
+    }
+    *ret = rel == GW_CHILD ? node->child : rel == GW_HWNDNEXT ? node->next : node->prev;
+    answered++;
+    found = TRUE;
+
+done:
+    pthread_mutex_unlock( &swlauncher_tree_lock );
+    return found;
+}
+
 HWND get_window_relative( HWND hwnd, UINT rel )
 {
     HWND retval = 0;
@@ -849,6 +1007,8 @@
         /* else fall through to server call */
     }
 
+    if (get_swlauncher_relative( hwnd, rel, &retval )) return retval;
+
     SERVER_START_REQ( get_window_tree )
     {
         req->handle = wine_server_user_handle( hwnd );
@@ -2386,6 +2546,7 @@
         }
     }
     SERVER_END_REQ;
+    if (!(swp_flags & SWP_NOZORDER)) swlauncher_tree_changed();
 
     if (ret)
     {
@@ -5488,6 +5649,7 @@
         }
         SERVER_END_REQ;
         user_unlock();
+        swlauncher_tree_changed();
         if (win->foreign_surface)
         {
             register_window_surface( win->foreign_surface, NULL );
@@ -5538,6 +5700,7 @@
         wine_server_call( req );
     }
     SERVER_END_REQ;
+    swlauncher_tree_changed();
 
     send_message( hwnd, WM_NCDESTROY, 0, 0 );
 
@@ -5792,6 +5955,7 @@
         SERVER_END_REQ;
     }
     user_unlock();
+    swlauncher_tree_changed();
 
     release_opengl_drawables( &drawables );
 
PATCH
    cat > "$ROOT/scripts/patches/swlauncher-netlist.patch" <<'PATCH' || stop 'could not add the fix for the network lookups.'
--- a/dlls/netprofm/list.c
+++ b/dlls/netprofm/list.c
@@ -1841,31 +1841,66 @@
     return FALSE;
 }
 
+/* SOLIDWORKS makes a new list whenever it is idle and after every picture it draws. Asking the system about
+ * every adapter takes milliseconds, so use the answer for a few seconds. */
+#define ADAPTERS_TIME 3000
+
+static SRWLOCK adapters_lock = SRWLOCK_INIT;
+
+static IP_ADAPTER_ADDRESSES *get_recent_adapters( GUID **ret_ids )
+{
+    static IP_ADAPTER_ADDRESSES *adapters;
+    static GUID *ids;
+    static ULONGLONG time;
+    IP_ADAPTER_ADDRESSES *aa;
+    unsigned int count = 0;
+    NET_LUID luid;
+
+    if (!adapters || GetTickCount64() - time >= ADAPTERS_TIME)
+    {
+        free( adapters );
+        free( ids );
+        ids = NULL;
+        if (!(adapters = get_network_adapters())) return NULL;
+        for (aa = adapters; aa; aa = aa->Next) count++;
+        if (!(ids = calloc( count, sizeof(*ids) )))
+        {
+            free( adapters );
+            return adapters = NULL;
+        }
+        for (aa = adapters, count = 0; aa; aa = aa->Next, count++)
+        {
+            ConvertInterfaceIndexToLuid( aa->IfIndex, &luid );
+            ConvertInterfaceLuidToGuid( &luid, &ids[count] );
+        }
+        time = GetTickCount64();
+    }
+    *ret_ids = ids;
+    return adapters;
+}
+
 static void init_networks( struct list_manager *mgr )
 {
     BOOL has_local, has_global;
     IP_ADAPTER_ADDRESSES *buf, *aa;
-    GUID id;
+    GUID id, *ids;
 
     FIXME( "no support for detecting network changes\n" );
 
     list_init( &mgr->networks );
     list_init( &mgr->connections );
 
-    if (!(buf = get_network_adapters())) return;
+    AcquireSRWLockExclusive( &adapters_lock );
+    if (!(buf = get_recent_adapters( &ids ))) goto done;
 
-    memset( &id, 0, sizeof(id) );
-    for (aa = buf; aa; aa = aa->Next)
+    for (aa = buf; aa; aa = aa->Next, ids++)
     {
         struct network *network;
         struct connection *connection;
-        NET_LUID luid;
 
+        id = *ids;
         if (!wcscmp( aa->FriendlyName, L"lo" )) continue;
 
-        ConvertInterfaceIndexToLuid(aa->IfIndex, &luid);
-        ConvertInterfaceLuidToGuid(&luid, &id);
-
         /* assume a one-to-one mapping between networks and connections */
         if (!(network = create_network( &id ))) goto done;
         if (!(connection = create_connection( &id )))
@@ -1906,7 +1941,7 @@
     }
 
 done:
-    free( buf );
+    ReleaseSRWLockExclusive( &adapters_lock );
 }
 
 HRESULT list_manager_create( void **obj )
PATCH
    cat > "$ROOT/scripts/patches/swlauncher-flush.c" <<'SOURCE' || stop 'could not add the fix for freezing.'
/* FlushProcessWriteBuffers, one thread at a time.
 *
 * Wine on a Mac does it by reading the registers of every thread (thread_get_state). For a translated program,
 * Rosetta holds a lock meanwhile and waits until the other thread answers. If that thread is just calling the same
 * function, it waits for the lock and never answers: both stay there, and soon the whole program. SOLIDWORKS froze
 * with six threads in it. kernel32.dll and kernelbase.dll pass the call on to here (flush.py). */
#include <windows.h>
#include <winternl.h>

NTSTATUS NTAPI NtFlushProcessWriteBuffers(void);
NTSTATUS NTAPI NtDelayExecution( BOOLEAN alertable, const LARGE_INTEGER *time );

static volatile LONG busy, begun, done;

__declspec(dllexport) void WINAPI Flush(void)
{
    LONG mine = InterlockedCompareExchange( &begun, 0, 0 );
    LARGE_INTEGER pause;
    int i;

    for (i = 0; i < 2000; i++)
    {
        /* one that began after this call did the work for it too */
        if (InterlockedCompareExchange( &done, 0, 0 ) - mine > 0) return;
        if (!InterlockedCompareExchange( &busy, 1, 0 ))
        {
            LONG number = InterlockedIncrement( &begun );
            NtFlushProcessWriteBuffers();
            InterlockedExchange( &done, number );
            InterlockedExchange( &busy, 0 );
            return;
        }
        pause.QuadPart = i < 20 ? 0 : -10000; /* 1 ms */
        NtDelayExecution( FALSE, &pause );
    }
    /* After two seconds every processor has long written its buffers. Never wait forever. */
}

BOOL WINAPI DllMainCRTStartup( HINSTANCE module, DWORD reason, void *reserved ) { return TRUE; }
SOURCE
    cat > "$ROOT/scripts/patches/swlauncher-flush.py" <<'PYTHON' || stop 'could not add the fix for freezing.'
"""swlauncher-flush.py IN OUT: makes kernel32.dll or kernelbase.dll pass FlushProcessWriteBuffers on to swlflush.dll."""
import re, sys

data = open(sys.argv[1], "rb").read()
new = b"swlflush.Flush\0"
found = [m.span(1) for m in re.finditer(rb"\0(ntdll\.NtFlushProcessWriteBuffers\0)", data, re.I)]
if len(found) == 1:
    start, end = found[0]
    data = data[:start] + new.ljust(end - start, b"\0") + data[end:]
elif found or data.count(b"\0" + new) != 1:
    sys.exit("%s: found the function %d times instead of once" % (sys.argv[1], len(found)))
open(sys.argv[2], "wb").write(data)
PYTHON
    cat > "$ROOT/scripts/patches/swlauncher-front.patch" <<'PATCH' || stop 'could not add the fix for the window order.'
--- a/dlls/winemac.drv/cocoa_window.m
+++ b/dlls/winemac.drv/cocoa_window.m
@@ -1778,6 +1778,34 @@
         *ancestorOfOther = otherAncestors.lastObject;;
     }
 
+    /* Since macOS 14 a program can only ask to come to the front, and SOLIDWORKS takes a minute to open, so its
+       windows stayed behind all others. Bring it to the front like a click in the Dock does: once for its first
+       window, and once for the main one. After that it never pushes itself forward. */
+    - (void) swlauncherComeToFront
+    {
+        static int stage;
+        struct { uint32_t high, low; } psn = { 0, 0 };
+        int32_t (*get_psn)(pid_t, void *);
+        int32_t (*set_front)(void *, uint32_t, uint32_t);
+        void *skylight;
+        NSRect frame, screen;
+
+        if (!macdrv_solidworks_process || stage == 2) return;
+        frame = [self frame];
+        screen = [([self screen] ?: [NSScreen mainScreen]) visibleFrame];
+        if (NSWidth(frame) > NSWidth(screen) * 0.6 && NSHeight(frame) > NSHeight(screen) * 0.5) stage = 2;
+        else if (stage || NSWidth(frame) < 200 || NSHeight(frame) < 100) return;
+        else stage = 1;
+
+        if ([NSApp isActive]) return;
+        skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
+        set_front = skylight ? dlsym(skylight, "_SLPSSetFrontProcessWithOptions") : NULL;
+        get_psn = dlsym(RTLD_DEFAULT, "GetProcessForPID");
+        if (set_front && get_psn && !get_psn(getpid(), &psn))
+            set_front(&psn, 0, 0x100 /* all its windows */ | 0x200 /* the user wants it */);
+        [[WineApplicationController sharedController] tryToActivateIgnoringOtherApps:YES];
+    }
+
     /* Returns whether or not the window was ordered in, which depends on if
        its frame intersects any screen. */
     - (void) orderBelow:(WineWindow*)prev orAbove:(WineWindow*)next activate:(BOOL)activate
@@ -1890,6 +1918,10 @@
             }
 
             NSEnableScreenUpdates();
+
+            if (!wasVisible)
+                [self performSelector:@selector(swlauncherComeToFront) withObject:nil afterDelay:0.1
+                              inModes:@[NSRunLoopCommonModes]];
 
             /* Cocoa may adjust the frame when the window is ordered onto the screen.
                Generate a frame-changed event just in case.  The back end will ignore
PATCH
    # A browser page that is not shown must not take the keyboard, or shortcuts go nowhere.
    cat > "$ROOT/scripts/patches/swlauncher-focus.patch" <<'PATCH' || stop 'could not add the fix for keyboard shortcuts.'
--- a/dlls/win32u/input.c
+++ b/dlls/win32u/input.c
@@ -2235,6 +2235,22 @@
     return prev;
 }
 
+/* swlauncher: the 3DEXPERIENCE page of SOLIDWORKS takes the keyboard when it has loaded, also while its tab is not
+ * shown. Keyboard shortcuts then went to a window that nobody sees, until a click somewhere took the keyboard back. */
+BOOL swlauncher_hidden_browser( HWND hwnd )
+{
+    static const WCHAR browser[] = u"Chrome_WidgetWin_1";
+    WCHAR buffer[64];
+    UNICODE_STRING name = { .Buffer = buffer, .MaximumLength = sizeof(buffer) };
+    const WCHAR *image = RtlGetCurrentPeb()->ProcessParameters->ImagePathName.Buffer, *base;
+
+    if (!hwnd || !image) return FALSE;
+    base = wcsrchr( image, '\\' );
+    if (wcsicmp( base ? base + 1 : image, u"sldworks.exe" )) return FALSE;
+    return NtUserGetClassName( hwnd, FALSE, &name ) == ARRAY_SIZE(browser) - 1 &&
+           !memcmp( buffer, browser, sizeof(browser) - sizeof(WCHAR) ) && !is_window_visible( hwnd );
+}
+
 /*****************************************************************
  *           NtUserSetFocus  (win32u.@)
  */
@@ -2255,6 +2271,7 @@
             return 0;
         }
         if (hwnd == previous) return previous;  /* nothing to do */
+        if (swlauncher_hidden_browser( hwnd )) return 0;
         for (;;)
         {
             HWND parent;
--- a/dlls/win32u/window.c
+++ b/dlls/win32u/window.c
@@ -5085,7 +5085,7 @@
 
         /* Revert focus to parent */
         hFocus = get_focus();
-        if (hwnd == hFocus)
+        if (hwnd == hFocus || (is_child( hwnd, hFocus ) && swlauncher_hidden_browser( hFocus )))
         {
             HWND parent = NtUserGetAncestor(hwnd, GA_PARENT);
             if (parent == get_desktop_window()) parent = 0;
--- a/dlls/win32u/win32u_private.h
+++ b/dlls/win32u/win32u_private.h
@@ -295,6 +295,7 @@
 extern BOOL is_window_enabled( HWND hwnd );
 extern BOOL is_window_unicode( HWND hwnd );
 extern BOOL is_window_visible( HWND hwnd );
+extern BOOL swlauncher_hidden_browser( HWND hwnd );
 extern BOOL is_zoomed( HWND hwnd );
 extern BOOL set_window_pixel_format( HWND hwnd, int format, BOOL internal );
 extern int get_window_pixel_format( HWND hwnd );
PATCH
    # SOLIDWORKS captures the buttons for sketch relations while the mouse is over them. The kit handles that for OK and Cancel only.
    cat > "$ROOT/scripts/patches/swlauncher-relations.patch" <<'PATCH' || stop 'could not add the fix for the relation buttons.'
--- a/dlls/comctl32_v6/button.c
+++ b/dlls/comctl32_v6/button.c
@@ -58,13 +58,26 @@
 
 WINE_DEFAULT_DEBUG_CHANNEL(button);
 
+/* swlauncher: the buttons that draw themselves in the PropertyManager, such as those for sketch relations, are
+ * captured while the mouse is over them too. Without this, no click on them counts. */
+static BOOL swlauncher_property_button(HWND hwnd)
+{
+    WCHAR caption[32];
+    HWND parent, page;
+
+    return (GetWindowLongW(hwnd, GWL_STYLE) & (WS_CHILD | BS_TYPEMASK)) == (WS_CHILD | BS_OWNERDRAW) &&
+        (parent = GetParent(hwnd)) && (page = GetParent(parent)) &&
+        GetWindowTextW(page, caption, ARRAY_SIZE(caption)) && !wcscmp(caption, L"dvePage ScrollView");
+}
+
 /* Scoped compatibility experiment: avoid a redundant capture notification in
  * SOLIDWORKS PropertyManager's already-captured confirmation buttons. */
 static BOOL sw_keep_button_capture(HWND hwnd)
 {
     WCHAR enabled[2], path[MAX_PATH], *base;
     int id = GetDlgCtrlID(hwnd);
-    if ((id != 4900 && id != 4903) || GetCapture() != hwnd) return FALSE;
+    if (GetCapture() != hwnd) return FALSE;
+    if ((id != 4900 && id != 4903) && !swlauncher_property_button(hwnd)) return FALSE;
     if (GetEnvironmentVariableW(L"SW_BUTTON_CAPTURE_GUARD", enabled, 2) != 1 || enabled[0] != '1')
         return FALSE;
     if (!GetModuleFileNameW(NULL, path, MAX_PATH)) return FALSE;
PATCH
    cat > "$ROOT/scripts/patches/swlauncher-glu32.patch" <<'PATCH' || stop 'could not add the fix for drawing curves.'
--- a/dlls/glu32/glu32.spec
+++ b/dlls/glu32/glu32.spec
@@ -1,40 +1,40 @@
-@ stdcall gluBeginCurve(ptr) wine_gluBeginCurve
+@ stdcall gluBeginCurve(ptr) swlnurbs.gluBeginCurve
 @ stdcall gluBeginPolygon(ptr)
-@ stdcall gluBeginSurface(ptr) wine_gluBeginSurface
-@ stdcall gluBeginTrim(ptr) wine_gluBeginTrim
+@ stdcall gluBeginSurface(ptr) swlnurbs.gluBeginSurface
+@ stdcall gluBeginTrim(ptr) swlnurbs.gluBeginTrim
 @ stdcall gluBuild1DMipmaps(long long long long long ptr)
 @ stdcall gluBuild2DMipmaps(long long long long long long ptr)
 @ stdcall gluCheckExtension(str ptr) wine_gluCheckExtension
 @ stdcall gluCylinder(ptr double double double long long)
-@ stdcall gluDeleteNurbsRenderer(ptr) wine_gluDeleteNurbsRenderer
+@ stdcall gluDeleteNurbsRenderer(ptr) swlnurbs.gluDeleteNurbsRenderer
 @ stdcall gluDeleteQuadric(ptr)
 @ stdcall gluDeleteTess(ptr)
 @ stdcall gluDisk(ptr double double long long)
-@ stdcall gluEndCurve(ptr) wine_gluEndCurve
+@ stdcall gluEndCurve(ptr) swlnurbs.gluEndCurve
 @ stdcall gluEndPolygon(ptr)
-@ stdcall gluEndSurface(ptr) wine_gluEndSurface
-@ stdcall gluEndTrim(ptr) wine_gluEndTrim
+@ stdcall gluEndSurface(ptr) swlnurbs.gluEndSurface
+@ stdcall gluEndTrim(ptr) swlnurbs.gluEndTrim
 @ stdcall gluErrorString(long) wine_gluErrorString
 @ stdcall gluErrorUnicodeStringEXT(long) wine_gluErrorUnicodeStringEXT
-@ stdcall gluGetNurbsProperty(ptr long ptr) wine_gluGetNurbsProperty
+@ stdcall gluGetNurbsProperty(ptr long ptr) swlnurbs.gluGetNurbsProperty
 @ stdcall gluGetString(long) wine_gluGetString
 @ stdcall gluGetTessProperty(ptr long ptr)
-@ stdcall gluLoadSamplingMatrices(ptr ptr ptr ptr) wine_gluLoadSamplingMatrices
+@ stdcall gluLoadSamplingMatrices(ptr ptr ptr ptr) swlnurbs.gluLoadSamplingMatrices
 @ stdcall gluLookAt(double double double double double double double double double)
-@ stdcall gluNewNurbsRenderer() wine_gluNewNurbsRenderer
+@ stdcall gluNewNurbsRenderer() swlnurbs.gluNewNurbsRenderer
 @ stdcall gluNewQuadric()
 @ stdcall gluNewTess()
 @ stdcall gluNextContour(ptr long)
-@ stdcall gluNurbsCallback(ptr long ptr) wine_gluNurbsCallback
-@ stdcall gluNurbsCurve(ptr long ptr long ptr long long) wine_gluNurbsCurve
-@ stdcall gluNurbsProperty(ptr long long) wine_gluNurbsProperty
-@ stdcall gluNurbsSurface(ptr long ptr long ptr long long ptr long long long) wine_gluNurbsSurface
+@ stdcall gluNurbsCallback(ptr long ptr) swlnurbs.gluNurbsCallback
+@ stdcall gluNurbsCurve(ptr long ptr long ptr long long) swlnurbs.gluNurbsCurve
+@ stdcall gluNurbsProperty(ptr long long) swlnurbs.gluNurbsProperty
+@ stdcall gluNurbsSurface(ptr long ptr long ptr long long ptr long long long) swlnurbs.gluNurbsSurface
 @ stdcall gluOrtho2D(double double double double)
 @ stdcall gluPartialDisk(ptr double double long long double double)
 @ stdcall gluPerspective(double double double double)
 @ stdcall gluPickMatrix(double double double double ptr)
 @ stdcall gluProject(double double double ptr ptr ptr ptr ptr ptr)
-@ stdcall gluPwlCurve(ptr long ptr long long) wine_gluPwlCurve
+@ stdcall gluPwlCurve(ptr long ptr long long) swlnurbs.gluPwlCurve
 @ stdcall gluQuadricCallback(ptr long ptr)
 @ stdcall gluQuadricDrawStyle(ptr long)
 @ stdcall gluQuadricNormals(ptr long)
PATCH
    # Wine ends SOLIDWORKS when it draws a NURBS curve or surface: glu32.dll has no code for them. Mesa has the original of SGI.
    local glu="$ROOT/cache/glu-9.0.3.tar.xz" nurbs="$ROOT/scripts/patches/swlnurbs"
    if ! printf '%s  %s\n' "$GLU_SHA" "$glu" | shasum -a 256 -c - >/dev/null 2>&1; then
        mkdir -p "$ROOT/cache"
        curl --proto '=https' -fsSL --retry 3 -o "$glu.part" "$GLU_URL" || stop 'the download of the code for drawing curves failed. Check the internet connection and run this again.'
        printf '%s  %s\n' "$GLU_SHA" "$glu.part" | shasum -a 256 -c - >/dev/null 2>&1 || { rm -f "$glu.part"; stop 'the code for drawing curves is not the file that was checked, so it was deleted.'; }
        mv "$glu.part" "$glu" || stop 'could not keep the code for drawing curves.'
    fi
    mkdir -p "$nurbs" || stop 'could not add the fix for drawing curves.'
    cat > "$nurbs/assert.h" <<'SOURCE' || stop 'could not add the fix for drawing curves.'
/* Used instead of the compiler's own file. Nothing in this library may end SOLIDWORKS: a problem ends only the drawing at hand. */
#undef assert
#define assert(x) ((x) ? (void)0 : swl_fail())
SOURCE
    cat > "$nurbs/swlnurbs.h" <<'SOURCE' || stop 'could not add the fix for drawing curves.'
/* Included before every file of the library. */
#ifndef SWLNURBS_H
#define SWLNURBS_H
#include <stdlib.h>
#include <setjmp.h>
extern __thread jmp_buf *swl_jump; /* set while a curve or surface is drawn */
void swl_fail( void );             /* goes back there, and the program gets a GLU error */
/* Trim loops that cross each other can make an outline that never ends. No real one takes this many steps. */
extern __thread int swl_steps;
static inline void swl_step( void ) { if (++swl_steps > 50000000) swl_fail(); }
/* What a drawing changes in OpenGL for a while, so that it is put back when the drawing ends early */
#include "gluos.h"
#include <GL/gl.h>
extern __thread int swl_open, swl_saved;
void swl_begin( void );   /* before a drawing */
void swl_restore( void ); /* after one that ended early */
#define glBegin(mode) (swl_open = 1, glBegin( mode ))
#define glEnd() (swl_open = 0, glEnd())
#define glPushAttrib(mask) (swl_saved++, glPushAttrib( mask ))
#define glPopAttrib() (swl_saved--, glPopAttrib())
/* See swleval.cc */
void swl_start( void );
void swl_enable( GLenum type, int on );
void swl_map1( GLenum type, GLfloat u0, GLfloat u1, GLint stride, GLint order, const GLfloat *points );
void swl_map2( GLenum type, GLfloat u0, GLfloat u1, GLint ustride, GLint uorder, GLfloat v0, GLfloat v1, GLint vstride, GLint vorder, const GLfloat *points );
void swl_grid( int nu, double u0, double u1, int nv, double v0, double v1 );
void swl_coord1( double u );
void swl_coord2( double u, double v );
void swl_point1( int i );
void swl_point2( int i, int j );
void swl_mesh1( GLenum mode, int from, int to );
void swl_mesh2( GLenum mode, int u0, int u1, int v0, int v1 );
#ifndef SWL_REFERENCE /* only for a test: with the functions of OpenGL itself */
#define glEnable(type) swl_enable( type, 1 )
#define glDisable(type) swl_enable( type, 0 )
#define glMap1f swl_map1
#define glMap2f swl_map2
#define glMapGrid1f(n, u0, u1) swl_grid( n, u0, u1, 1, 0, 1 )
#define glMapGrid2f swl_grid
#define glMapGrid2d swl_grid
#define glEvalCoord1f swl_coord1
#define glEvalCoord2f swl_coord2
#define glEvalPoint1 swl_point1
#define glEvalPoint2 swl_point2
#define glEvalMesh1 swl_mesh1
#define glEvalMesh2 swl_mesh2
#endif
#define abort() swl_fail()
#define exit(code) swl_fail()
/* The library's debug messages: this stands in for its mystdio.h */
#define __glumystdio_h_
inline void _glu_dprintf( const char *, ... ) { }
#endif
SOURCE
    cat > "$nurbs/swlnurbs.cc" <<'SOURCE' || stop 'could not add the fix for drawing curves.'
#include "swlnurbs.h"
__thread jmp_buf *swl_jump;
__thread int swl_open, swl_saved, swl_steps;
static __thread GLint mode[2];
void swl_fail( void )
{
    jmp_buf *jump = swl_jump;
    swl_jump = 0;
    swl_steps = 0;
    if (jump) longjmp( *jump, 28 ); /* GLU_NURBS_ERROR28, as for other problems with a shape */
}
void swl_restore( void )
{
    if (swl_open) glEnd();
    while (swl_saved > 0) glPopAttrib();
    glPolygonMode( GL_FRONT, mode[0] );
    glPolygonMode( GL_BACK, mode[1] );
}

void swl_begin( void )
{
    swl_steps = swl_open = swl_saved = 0;
    glGetIntegerv( GL_POLYGON_MODE, mode );
    swl_start();
}
SOURCE
    cat > "$nurbs/swleval.cc" <<'SOURCE' || stop 'could not add the fix for drawing curves.'
/* The curve functions of OpenGL (evaluators), drawn with ordinary points, lines and triangles. WineMetalGL, which draws
   SOLIDWORKS on a Mac, does not have them. Only what the NURBS library uses, and as OpenGL 2.1, section 5.1, describes it. */
#include "swlnurbs.h"
#undef glEnable
#undef glDisable
#include <math.h>
#include <string.h>

enum { ORDER = 24, KINDS = 9 }; /* the library takes no higher order */

/* GL_MAP1_COLOR_4, INDEX, NORMAL, TEXTURE_COORD_1 to 4, VERTEX_3 and VERTEX_4 follow each other, and so do those of GL_MAP2 */
static const int sizes[KINDS] = { 4, 1, 3, 1, 2, 3, 4, 3, 4 };
enum { COLOR, INDEX, NORMAL, TEXTURE, VERTEX3 = 7, VERTEX4 };

struct Map
{
    bool on, made;
    int uorder, vorder;
    float u0, u1, v0, v1;
    float at[ORDER * ORDER * 4];
};

struct Maps
{
    Map curve[KINDS], surface[KINDS];
    int nu, nv;
    double u0, u1, v0, v1;
    enum { NO, YES, UNLESS_GIVEN } normals; /* worked out from the surface */
};

static __thread Maps *maps;

static Map *find( GLenum type, bool *surface )
{
    *surface = type >= GL_MAP2_COLOR_4 && type < (GLenum)GL_MAP2_COLOR_4 + KINDS;
    if (!*surface && !(type >= GL_MAP1_COLOR_4 && type < (GLenum)GL_MAP1_COLOR_4 + KINDS)) return 0;
    if (!maps && !(maps = (Maps *)calloc( 1, sizeof(*maps) ))) return 0;
    return *surface ? &maps->surface[type - GL_MAP2_COLOR_4] : &maps->curve[type - GL_MAP1_COLOR_4];
}

void swl_enable( GLenum type, int on )
{
    bool surface;
    Map *map = find( type, &surface );
    if (map) map->on = on;
    else if (on) glEnable( type );
    else glDisable( type );
}

static void store( GLenum type, float u0, float u1, int ustride, int uorder, float v0, float v1, int vstride, int vorder, const GLfloat *points )
{
    bool surface;
    Map *map = find( type, &surface );
    if (!map) return;
    int size = sizes[map - (surface ? maps->surface : maps->curve)];
    map->made = false;
    if (uorder < 1 || vorder < 1 || uorder > ORDER || vorder > ORDER || u0 == u1 || v0 == v1) return;
    map->uorder = uorder; map->vorder = vorder;
    map->u0 = u0; map->u1 = u1; map->v0 = v0; map->v1 = v1;
    for (int i = 0; i < uorder; i++)
        for (int j = 0; j < vorder; j++)
            memcpy( map->at + (i * vorder + j) * size, points + i * ustride + j * vstride, size * sizeof(float) );
    map->made = true;
}

void swl_map1( GLenum type, GLfloat u0, GLfloat u1, GLint stride, GLint order, const GLfloat *points )
{
    store( type, u0, u1, stride, order, 0, 1, 0, 1, points );
}

void swl_map2( GLenum type, GLfloat u0, GLfloat u1, GLint ustride, GLint uorder, GLfloat v0, GLfloat v1, GLint vstride, GLint vorder, const GLfloat *points )
{
    store( type, u0, u1, ustride, uorder, v0, v1, vstride, vorder, points );
}

void swl_grid( int nu, double u0, double u1, int nv, double v0, double v1 )
{
    if (!maps) return;
    maps->nu = nu; maps->u0 = u0; maps->u1 = u1;
    maps->nv = nv; maps->v0 = v0; maps->v1 = v1;
}

/* The weights of the control points at t, and how fast they change */
static void weights( int order, double t, double *w, double *d )
{
    double lower[ORDER];
    memset( d, 0, order * sizeof(*d) );
    w[0] = 1;
    for (int n = 1; n < order; n++)
    {
        if (n == order - 1) memcpy( lower, w, n * sizeof(*w) );
        w[n] = 0;
        for (int i = n; i >= 0; i--) w[i] = (i < n ? w[i] * (1 - t) : 0) + (i ? w[i - 1] * t : 0);
    }
    if (order > 1)
        for (int i = 0; i < order; i++) d[i] = (order - 1) * ((i ? lower[i - 1] : 0) - (i < order - 1 ? lower[i] : 0));
}

static void evaluate( const Map *map, int size, double u, double v, double *at, double *du, double *dv )
{
    double wu[ORDER], su[ORDER], wv[ORDER], sv[ORDER];
    weights( map->uorder, (u - map->u0) / (map->u1 - map->u0), wu, su );
    weights( map->vorder, (v - map->v0) / (map->v1 - map->v0), wv, sv );
    for (int k = 0; k < size; k++) at[k] = du[k] = dv[k] = 0;
    for (int i = 0; i < map->uorder; i++)
        for (int j = 0; j < map->vorder; j++)
            for (int k = 0; k < size; k++)
            {
                double p = map->at[(i * map->vorder + j) * size + k];
                at[k] += wu[i] * wv[j] * p;
                du[k] += su[i] * wv[j] * p;
                dv[k] += wu[i] * sv[j] * p;
            }
}

static const Map *use( const Map *set, int kind ) { return set[kind].on && set[kind].made ? &set[kind] : 0; }

static void point( const Map *set, double u, double v )
{
    double at[4], du[4], dv[4];
    const Map *map;
    if ((map = use( set, COLOR ))) { evaluate( map, 4, u, v, at, du, dv ); glColor4f( at[0], at[1], at[2], at[3] ); }
    for (int size = 4; size > 0; size--)
        if ((map = use( set, TEXTURE + size - 1 )))
        {
            at[1] = at[2] = 0; at[3] = 1;
            evaluate( map, size, u, v, at, du, dv );
            glTexCoord4f( at[0], at[1], at[2], at[3] );
            break;
        }
    const Map *four = use( set, VERTEX4 ), *vertex = four ? four : use( set, VERTEX3 );
    map = use( set, NORMAL );
    bool work = set == maps->surface && (maps->normals == Maps::YES || (maps->normals == Maps::UNLESS_GIVEN && !map));
    if (map && !work) { evaluate( map, 3, u, v, at, du, dv ); glNormal3f( at[0], at[1], at[2] ); }
    if (!vertex) return;
    at[3] = 1; du[3] = dv[3] = 0;
    evaluate( vertex, four ? 4 : 3, u, v, at, du, dv );
    if (work)
    {
        for (int k = 0; k < 3; k++) { du[k] = du[k] * at[3] - du[3] * at[k]; dv[k] = dv[k] * at[3] - dv[3] * at[k]; }
        double n[3] = { du[1] * dv[2] - du[2] * dv[1], du[2] * dv[0] - du[0] * dv[2], du[0] * dv[1] - du[1] * dv[0] };
        double length = sqrt( n[0] * n[0] + n[1] * n[1] + n[2] * n[2] );
        if (length > 0) glNormal3f( n[0] / length, n[1] / length, n[2] / length ); /* else the one before it is the best there is */
    }
    /* The same place, and this call is the faster one on a Mac */
    if (at[3] > 0) glVertex3f( at[0] / at[3], at[1] / at[3], at[2] / at[3] );
    else glVertex4f( at[0], at[1], at[2], at[3] );
}

static double place( int i, int n, double from, double to ) { return i == n ? to : from + i * (to - from) / n; }
static double gridu( int i ) { return place( i, maps->nu, maps->u0, maps->u1 ); }
static double gridv( int j ) { return place( j, maps->nv, maps->v0, maps->v1 ); }

void swl_coord1( double u ) { if (maps) point( maps->curve, u, 0 ); }
void swl_coord2( double u, double v ) { if (maps) point( maps->surface, u, v ); }
void swl_point1( int i ) { if (maps && maps->nu > 0) swl_coord1( gridu( i ) ); }
void swl_point2( int i, int j ) { if (maps && maps->nu > 0 && maps->nv > 0) swl_coord2( gridu( i ), gridv( j ) ); }

void swl_mesh1( GLenum mode, int from, int to )
{
    glBegin( mode == GL_POINT ? GL_POINTS : GL_LINE_STRIP );
    for (int i = from; i <= to; i++) swl_point1( i );
    glEnd();
}

void swl_mesh2( GLenum mode, int u0, int u1, int v0, int v1 )
{
    if (mode == GL_FILL)
        for (int j = v0; j < v1; j++)
        {
            glBegin( GL_QUAD_STRIP );
            for (int i = u0; i <= u1; i++) { swl_point2( i, j ); swl_point2( i, j + 1 ); }
            glEnd();
        }
    else if (mode == GL_LINE)
    {
        for (int j = v0; j <= v1; j++)
        {
            glBegin( GL_LINE_STRIP );
            for (int i = u0; i <= u1; i++) swl_point2( i, j );
            glEnd();
        }
        for (int i = u0; i <= u1; i++)
        {
            glBegin( GL_LINE_STRIP );
            for (int j = v0; j <= v1; j++) swl_point2( i, j );
            glEnd();
        }
    }
    else
    {
        glBegin( GL_POINTS );
        for (int i = u0; i <= u1; i++)
            for (int j = v0; j <= v1; j++) swl_point2( i, j );
        glEnd();
    }
}

/* Whether OpenGL remembers GL_AUTO_NORMAL. WineMetalGL accepts it, but always says that it is off. */
static bool knows_normals( void )
{
    static int known; /* 0 = not tried yet */
    GLint list = 0;
    if (known) return known > 0;
    glGetIntegerv( GL_LIST_INDEX, &list );
    if (list) return true; /* trying would change the list */
    glEnable( GL_AUTO_NORMAL );
    known = glIsEnabled( GL_AUTO_NORMAL ) ? 1 : -1;
    glDisable( GL_AUTO_NORMAL );
    return known > 0;
}

/* At the start of each curve or surface: nothing is left of the one before it */
void swl_start( void )
{
    bool surface;
    if (!find( GL_MAP2_COLOR_4, &surface )) return;
    for (int i = 0; i < KINDS; i++) maps->curve[i].on = maps->surface[i].on = maps->curve[i].made = maps->surface[i].made = false;
    if (glIsEnabled( GL_AUTO_NORMAL )) maps->normals = Maps::YES;
    else maps->normals = glIsEnabled( GL_LIGHTING ) && !knows_normals() ? Maps::UNLESS_GIVEN : Maps::NO;
}
SOURCE
    cat > "$nurbs/swlnurbs.def" <<'SOURCE' || stop 'could not add the fix for drawing curves.'
LIBRARY swlnurbs.dll
EXPORTS
gluBeginCurve
gluBeginSurface
gluBeginTrim
gluDeleteNurbsRenderer
gluEndCurve
gluEndSurface
gluEndTrim
gluGetNurbsProperty
gluLoadSamplingMatrices
gluNewNurbsRenderer
gluNurbsCallback
gluNurbsCurve
gluNurbsProperty
gluNurbsSurface
gluPwlCurve
SOURCE
    cat > "$nurbs/prepare.py" <<'SOURCE' || stop 'could not add the fix for drawing curves.'
"""prepare.py FOLDER: changes libnurbs of Mesa's GLU so that problems in a drawing end only that drawing."""
import os, sys

def edit(name, changes):
    path = os.path.join(sys.argv[1], name)
    with open(path, encoding="utf-8") as file:
        text = file.read()
    for old, new, times in changes:
        if text.count(old) != times:
            sys.exit("%s: found %r %d times instead of %d" % (path, old, text.count(old), times))
        text = text.replace(old, new)
    with open(path, "w", encoding="utf-8") as file:
        file.write(text)

edit("internals/nurbstess.cc", [
    # setjmp was called inside a function that had returned by the time of the jump
    ("errval = ::mysetjmp( jumpbuffer );", "swl_begin(); swl_jump = &jumpbuffer->buf; errval = setjmp( jumpbuffer->buf );", 2),
    ("\tdo_freecurveall( currentCurve );\n\tresetObjects();", "\tswl_jump = 0;\n\tdo_freecurveall( currentCurve );\n\tresetObjects();", 1),
    ("    do_freeall( );\n    resetObjects();", "    swl_jump = 0;\n    do_freeall( );\n    resetObjects();", 1),
    # An error left glBegin open and the saved state in place
    ("} else {\n\tif( ! playBack ) endrender();\n\tdo_nurbserror( errval );", "} else {\n\tswl_restore();\n\tif( ! playBack ) endrender();\n\tdo_nurbserror( errval );", 1),
    ("} else {\n\t    if( ! playBack ) endrender();\n\t    do_nurbserror( errval );", "} else {\n\t    swl_restore();\n\t    if( ! playBack ) endrender();\n\t    do_nurbserror( errval );", 1),
    # A curve without valid data has no type
    ("    assert( curve->curvetype != ct_none );\n\n    if( curve->curvetype == ct_nurbscurve ) {", "    if( curve->curvetype == ct_nurbscurve ) {", 1),
])
edit("nurbtess/directedLine.h", [
    ("getPrev() {return prev;}", "getPrev() {swl_step(); return prev;}", 1),
    ("getNext() {return next;}", "getNext() {swl_step(); return next;}", 1),
])
# The curve functions of OpenGL leave the current color, normal and texture place as they were; the ones of swleval.cc do not
edit("interface/glsurfeval.cc", [("  else\n    {\n      glPushAttrib((GLbitfield) GL_EVAL_BIT);", "  else\n    {\n      glPushAttrib((GLbitfield) (GL_EVAL_BIT | GL_CURRENT_BIT));", 1)])
edit("interface/glcurveval.cc", [("glPushAttrib((GLbitfield) GL_EVAL_BIT);", "glPushAttrib((GLbitfield) (GL_EVAL_BIT | GL_CURRENT_BIT));", 1)])
SOURCE
    cat > "$ROOT/scripts/swlauncher-nurbs.sh" <<'BUILD' && chmod +x "$ROOT/scripts/swlauncher-nurbs.sh" || stop 'could not add the fix for drawing curves.'
#!/bin/zsh
# swlauncher-nurbs.sh SOURCE WORK: builds WORK/swlnurbs.dll, the NURBS curves and surfaces that Wine's glu32.dll does not have.
# SOURCE is Mesa's GLU, whose code for them is the original of SGI. Needs llvm-mingw on the PATH.
set -eu
here="${0:A:h}/patches/swlnurbs"
mkdir -p "$2/nurbs" "$2/objects"
tar -xJf "$1" -C "$2/nurbs" --strip-components 1
cp "$here"/*.{h,cc,def} "$2/nurbs/"
cd "$2/nurbs"
python3 -I "$here/prepare.py" src/libnurbs
print -l src/libnurbs/**/*.cc swlnurbs.cc swleval.cc | xargs -P 6 -n 1 /bin/sh -c 'x86_64-w64-mingw32-clang++ -O2 -w -DLIBRARYBUILD \
    -include swlnurbs.h -fno-exceptions -fno-rtti -I. -Iinclude -Isrc/include -Isrc/libnurbs/internals -Isrc/libnurbs/interface \
    -Isrc/libnurbs/nurbtess -c "$1" -o "../objects/$(basename "$1" .cc).o"' build
x86_64-w64-mingw32-clang++ -shared -static -s -o ../swlnurbs.dll swlnurbs.def ../objects/*.o -lopengl32
BUILD
    # The kit does not build these DLLs. The copies in the prefix have to match the ones of Wine.
    cat > "$ROOT/scripts/swlauncher-network.sh" <<'BUILD' && chmod +x "$ROOT/scripts/swlauncher-network.sh" || stop 'could not add the network fix.'
#!/bin/zsh
# Written by swlauncher, run by build-mac-gdi.sh: builds and installs wbemprox.dll, netprofm.dll, glu32.dll, swlnurbs.dll and swlflush.dll.
set -eu
source "${0:A:h}/env.sh"
export PATH="$(sw_build_path "$(sw_mingw_bin)")" TMPDIR="$SW_BUILD_DIR/tmp"
dlls=(dlls/wbemprox/x86_64-windows/wbemprox.dll dlls/netprofm/x86_64-windows/netprofm.dll dlls/glu32/x86_64-windows/glu32.dll)
sw_native_build make -C "$1" -j"$(/usr/sbin/sysctl -n hw.ncpu)" $dlls >> "$ROOT/logs/winemac-gdi-build.log" 2>&1
lib="$WINE_APP/Contents/Resources/wine/lib/wine/x86_64-windows" system="$WINEPREFIX/drive_c/windows/system32"
install_dll() { # install_dll BUILT PLACE
    [[ ! -f "$2" || -f "$2.stock" ]] || cp "$2" "$2.stock"
    cp "$1" "$2.new"
    mv "$2.new" "$2"
}
# For NURBS curves and surfaces. Made before the first file changes, and in place before glu32.dll, which needs it.
work="$(mktemp -d "$TMPDIR/swlnurbs.XXXXXX")"
"$ROOT/scripts/swlauncher-nurbs.sh" "$ROOT/cache/glu-9.0.3.tar.xz" "$work" >> "$ROOT/logs/winemac-gdi-build.log" 2>&1
install_dll "$work/swlnurbs.dll" "$lib/swlnurbs.dll"
install_dll "$work/swlnurbs.dll" "$system/swlnurbs.dll"
rm -r "$work"
install_dll "$1/$dlls[3]" "$lib/glu32.dll"
install_dll "$1/$dlls[3]" "$system/glu32.dll"
install_dll "$1/$dlls[1]" "$lib/wbemprox.dll"
install_dll "$1/$dlls[1]" "$system/wbem/wbemprox.dll"
install_dll "$1/$dlls[2]" "$lib/netprofm.dll"
install_dll "$1/$dlls[2]" "$system/netprofm.dll"
# Against freezing: see swlauncher-flush.c. Everything is made before the first file changes.
work="$(mktemp -d "$TMPDIR/swlflush.XXXXXX")"
x86_64-w64-mingw32-clang -O2 -shared -nostdlib -Wl,-e,DllMainCRTStartup "$ROOT/scripts/patches/swlauncher-flush.c" -lntdll \
    -o "$work/swlflush.dll" >> "$ROOT/logs/winemac-gdi-build.log" 2>&1
n=0
for file in {$lib,$system}/{kernel32,kernelbase}.dll; do
    n=$(( n + 1 ))
    python3 -I "$ROOT/scripts/patches/swlauncher-flush.py" "$file" "$work/$n"
done
install_dll "$work/swlflush.dll" "$lib/swlflush.dll"
install_dll "$work/swlflush.dll" "$system/swlflush.dll"
n=0
for file in {$lib,$system}/{kernel32,kernelbase}.dll; do
    n=$(( n + 1 ))
    install_dll "$work/$n" "$file"
done
rm -r "$work"
# The Custom Properties tab of SOLIDWORKS is a WPF page. Drawn by the graphics card, such a page does not show up inside
# another window. This is Microsoft's own setting for drawing without it. Wine is not running now, so write to its file.
registry="$WINEPREFIX/user.reg"
grep -q '^"DisableHWAcceleration"=dword:00000001' "$registry" ||
    printf '\n[Software\\\\Microsoft\\\\Avalon.Graphics]\n"DisableHWAcceleration"=dword:00000001\n' >> "$registry"
BUILD
    # After the kit's own patches to the same files, and before it compiles. Lines of older versions go.
    awk '/swlauncher/ {next}
        /^mingw_bin=/ {
            print "grep -q is_swlauncher_scroll \"$SRC/dlls/win32u/dce.c\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-scroll.patch\""
            print "grep -q swlauncher_trackpad \"$SRC/dlls/winemac.drv/cocoa_app.m\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-trackpad.patch\""
            print "grep -q \"Report the first type before the folder\" \"$SRC/dlls/comdlg32/itemdlg.c\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-open.patch\""
            print "grep -q \"Only adapters in use\" \"$SRC/dlls/wbemprox/builtin.c\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-network.patch\""
            print "grep -q swlauncher_tree_changed \"$SRC/dlls/win32u/window.c\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-windows.patch\""
            print "grep -q swlauncher_hidden_browser \"$SRC/dlls/win32u/input.c\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-focus.patch\""
            print "grep -q swlauncherComeToFront \"$SRC/dlls/winemac.drv/cocoa_window.m\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-front.patch\""
            print "grep -q get_recent_adapters \"$SRC/dlls/netprofm/list.c\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-netlist.patch\""
            print "grep -q swlnurbs \"$SRC/dlls/glu32/glu32.spec\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-glu32.patch\""
            found = 1
        }
        {print}
        END {if (!found) exit 1
            print "\"$ROOT/scripts/swlauncher-network.sh\" \"$OBJ\""}' \
        "$build" > "$build.new" && cat "$build.new" > "$build" && rm "$build.new" || stop 'could not add the fixes.'
    # The kit runs this one last, so it also writes down that everything is done.
    awk '/swlauncher/ {next}
        /^mingw_bin=/ {
            print "grep -q swlauncher_property_button \"$SRC/dlls/comctl32_v6/button.c\" || patch -d \"$SRC\" -p1 -s -N < \"$ROOT/scripts/patches/swlauncher-relations.patch\""
            found = 1
        }
        {print}
        END {if (!found) exit 1
            print "print " version " > \"$ROOT/.swlauncher-fixes-9\""}' version="$VERSION" \
        "$buttons" > "$buttons.new" && cat "$buttons.new" > "$buttons" && rm "$buttons.new" || stop 'could not add the fix for the relation buttons.'
}

# Build the fix into an installed SOLIDWORKS. Only Wine's own files change.
update() {
    [ -f "$ROOT/.swlauncher" ] || stop "SOLIDWORKS was not installed by this program, so it cannot be updated by it."
    # An experiment of try.sh goes away first; its patches may differ from the released ones.
    if [ "${SWL_TRY:-0}" != 1 ] && [ -f "$MINE/try/undo.sh" ]; then
        /bin/zsh "$MINE/try/undo.sh" < /dev/null || stop 'could not remove the experiment. Quit SOLIDWORKS, wait half a minute, then try again.'
    fi
    versions
    if [ -f "$FIXED" ]; then
        say 'Everything is up to date.'
        emit finished "Everything is up to date (version $(fixes_version))."
        return 0
    fi
    local before
    before="$(fixes_version)"
    if ps -axo comm= | grep -q 'SolidWorksWine/.*/wineserver$'; then
        stop 'SOLIDWORKS is still running. Save your work and quit it, wait half a minute, then try again.'
    fi
    # The experiment against freezing is part of this version now. Its undo script puts Wine's own files back.
    if [ -f "$MINE/freeze/undo.sh" ]; then
        /bin/zsh "$MINE/freeze/undo.sh" < /dev/null || stop 'could not remove the experiment against freezing. Please make a report.'
    fi
    emit stage update 'updating the Windows parts'
    download
    # Without the files of the first build, Wine is compiled again, which takes about 15 minutes.
    if ! PATH="/usr/bin:/bin:/usr/sbin:/sbin" LANG="${LANG:-en_US.UTF-8}" caffeinate -i /bin/zsh -c '
        set -e
        cd "$1"
        scripts/01-storage.sh --existing
        source scripts/env.sh
        [[ -f "$SW_BUILD_DIR/obj-wine-$WINE_VERSION/Makefile" ]] || SW_BUILD_ONLY=1 scripts/build-shell32.sh
        scripts/build-mac-gdi.sh
        scripts/build-button-capture.sh' update "$ROOT" < /dev/null; then
        tail -n 20 "$ROOT/logs/winemac-gdi-build.log" "$ROOT/logs/button-capture-build.log" 2>/dev/null
        stop 'the update did not work. SOLIDWORKS should still open as before. Please make a report.'
    fi
    [ -f "$FIXED" ] || stop 'the update did not finish. Please make a report.'
    say "Updated the fixes for Wine: $before -> $(fixes_version). Keyboard shortcuts should work right after SOLIDWORKS opens, and the buttons for sketch relations work."
    emit finished "Updated to version $(fixes_version). Keyboard shortcuts should work right after SOLIDWORKS opens, and the buttons for sketch relations work."
}

# Record a problem inside SOLIDWORKS while it happens: problem/record.py, next to this script in the app.
record() {
    local here work gh='' candidate n=0
    here="$(cd "$(dirname "$0")" && pwd)/problem"
    [ -d "$APP" ] && [ -f "$ROOT/scripts/env.sh" ] && [ -f "$here/record.py" ] || stop 'SOLIDWORKS is not installed here.'
    if ps -axo args= | grep -q '[p]roblem/record[.]py'; then stop 'a recording is already running.'; fi
    while ps -axo comm= | grep -q 'SolidWorksWine/.*/wineserver$'; do
        [ "$n" -lt 45 ] || stop 'SOLIDWORKS is still open. Save your work, quit it (or use Force Quit), then click Record a problem again.'
        [ "$n" != 0 ] || ! ps -axo args= | grep -i '[s]ldworks[.]exe' > /dev/null || stop 'SOLIDWORKS is open. Save your work, quit it, then click Record a problem again.'
        n=$((n + 1)); sleep 2
    done
    for candidate in /opt/homebrew/bin/gh /usr/local/bin/gh "$HOME/.local/bin/gh" "$(command -v gh)"; do
        if [ -z "$gh" ] && [ -x "$candidate" ] && "$candidate" auth status > /dev/null 2>&1; then gh="$candidate"; fi
    done
    rm -f "$MINE/recording"
    work="$(mktemp -d /private/tmp/swl-problem.XXXXXX)" || stop 'could not make a temporary folder.'
    PATH="/usr/bin:/bin:/usr/sbin:/sbin" /bin/zsh -c '
        set -e
        "$2/scripts/01-storage.sh" --existing > /dev/null
        source "$2/scripts/env.sh"
        "$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -o "$5/watch.exe" "$1/watch.c" -luser32
        exec caffeinate -di python3 "$1/record.py" "$4" "$2" "$3" "$5"' record "$here" "$ROOT" "$APP" "$gh" "$work" < /dev/null 2>> "$LOG" \
        || stop "the recording did not work. Details: $LOG"
}

# End SOLIDWORKS without asking it. After its window closes, parts of it can hang, and the launcher
# refuses to open it again until they are gone. Only three kinds of programs are ended: those of the
# SolidWorks app, those of Wine's server for SOLIDWORKS, and those that run from this copy of Wine.
# Another Wine, CrossOver and everything else on the Mac stay as they are.
force_quit() {
    [ -d "$APP" ] && [ -f "$ROOT/scripts/env.sh" ] || stop 'SOLIDWORKS is not installed here.'
    local places wine prefix left round ended=0 waited server
    places="$(PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/zsh -c 'source "$1/scripts/env.sh" && print -r -- "${WINE_APP:A}" && print -r -- "${WINEPREFIX:A}"' places "$ROOT" < /dev/null)" \
        || stop 'could not find the Wine that runs SOLIDWORKS. Restart the Mac instead.'
    wine="$(printf '%s\n' "$places" | sed -n 1p)/Contents/Resources/wine"
    prefix="$(printf '%s\n' "$places" | sed -n 2p)"
    case "$wine" in /?*/Contents/Resources/wine) ;; *) stop 'could not find the Wine that runs SOLIDWORKS. Restart the Mac instead.' ;; esac
    say 'Closing SOLIDWORKS'

    parts() { # the process numbers, one on each line
        { ps -xww -o pid= -o args= | SWL_PLACE="$APP/Contents/" awk 'index($0, ENVIRON["SWL_PLACE"]) {print $1}'
          lsof -nP -u "$(id -u)" -Fpn 2>/dev/null | SWL_PLACE="$wine/" awk '
            /^p/ {pid = substr($0, 2); next}
            /^n/ && index($0, ENVIRON["SWL_PLACE"]) == 2 {print pid}'
        } | sort -un
    }

    for round in 1 2 3 4 5 6; do
        left="$(parts)"
        [ -n "$left" ] || break
        [ "$round" != 1 ] || ended="$(printf '%s\n' "$left" | wc -l | tr -d ' ')"
        # The launcher first: it would wait for the rest, or start some of it again.
        ps -xww -o pid= -o args= | SWL_PLACE="$APP/Contents/" awk 'index($0, ENVIRON["SWL_PLACE"]) {print $1}' | xargs kill -9 2>/dev/null
        if [ "$round" = 1 ] && [ -x "$wine/bin/wineserver" ]; then
            WINEPREFIX="$prefix" "$wine/bin/wineserver" -k > /dev/null 2>&1 < /dev/null &
            disown
            server=$! waited=0
            while kill -0 "$server" 2>/dev/null && [ "$waited" -lt 10 ]; do sleep 0.5; waited=$((waited + 1)); done
            kill -9 "$server" 2>/dev/null
            left="$(parts)"
        fi
        [ -z "$left" ] || printf '%s\n' "$left" | xargs kill -9 2>/dev/null
        sleep 0.5
    done
    left="$(parts)"
    if [ -n "$left" ]; then
        ps -o pid= -o stat= -o comm= -p "$(printf '%s\n' "$left" | paste -sd , -)"
        stop 'macOS could not end the parts listed above. Restart the Mac, then open SOLIDWORKS again.'
    fi
    if [ "$ended" = 0 ]; then say 'Nothing of SOLIDWORKS was running. You can open it.'
    else say "SOLIDWORKS is closed ($ended parts ended). You can open it again."; fi
}

# The kit downloads a Chrome of its own for the sign-in. Use the installed Firefox instead, in a
# separate profile that says it is on Windows; otherwise the site does not offer the downloads.
use_firefox() {
    sed -i '' 's/Chrome/Firefox/g' "$ROOT/scripts/install-guided.sh" "$ROOT/scripts/tools/installer-ui.zsh" ||
        stop 'could not switch the installer to Firefox.'
    # Finishing a half-done install would first update the kit to a release nobody here has checked.
    sed -i '' 's|^\( *\)SW_INSTALL_DIR="$ROOT" zsh "$ROOT/install.sh" --update$|\1python3 "$ROOT/scripts/tools/configure-shortcut.py" "$shortcut" "$SW_CONFIG_FILE"; "$ROOT/scripts/09-mac-launcher.sh"|' \
        "$ROOT/scripts/install-guided.sh" || stop 'could not pin the installer.'
    cat > "$ROOT/scripts/open-dashboard.sh" <<'DASHBOARD' || stop 'could not switch the installer to Firefox.'
#!/bin/bash
# Written by swlauncher. Usage: open-dashboard.sh URL. Stopping this script closes the browser.
set -eu
app=/Applications/Firefox.app
[ -x "$app/Contents/MacOS/firefox" ] || app="$HOME/Applications/Firefox.app"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
major="${version%%.*}"
# The kit passes one profile for the whole install and deletes it at the end.
profile="${SW_DASHBOARD_PROFILE:-}"
own=0
if [ -z "$profile" ]; then profile="$(mktemp -d /private/tmp/dashboard-profile.XXXXXX)"; own=1; fi
browser=''
trap 'if [ -n "$browser" ]; then kill "$browser" 2>/dev/null; wait "$browser" 2>/dev/null; fi; if [ "$own" = 1 ]; then rm -rf "$profile"; fi' EXIT
trap 'set +e; exit 143' HUP INT TERM
mkdir -p "$profile"
cat > "$profile/user.js" <<PREFS
user_pref("general.useragent.override", "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:$major.0) Gecko/20100101 Firefox/$major.0");
user_pref("general.platform.override", "Win32");
user_pref("general.oscpu.override", "Windows NT 10.0; Win64; x64");
user_pref("general.appversion.override", "5.0 (Windows)");
user_pref("privacy.resistFingerprinting", false);
user_pref("signon.rememberSignons", false);
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("browser.aboutwelcome.enabled", false);
user_pref("datareporting.policy.dataSubmissionEnabled", false);
user_pref("browser.sessionstore.resume_from_crash", false);
PREFS
"$app/Contents/MacOS/firefox" --no-remote --new-instance --profile "$profile" "$1" &
browser=$!
wait "$browser"
DASHBOARD
    chmod +x "$ROOT/scripts/open-dashboard.sh"
}

# Keep a copy of this script and put a report button on the desktop.
keep() {
    mkdir -p "$MINE" && chmod 700 "$MINE" || stop "could not create $MINE."
    [ -z "${SWL_REPORTS:-}" ] || say "$SWL_REPORTS" > "$MINE/reports"
    [ "$0" -ef "$MINE/install.sh" ] || cp "$0" "$MINE/install.sh" || stop 'save this script to a file and run that file.'
    if [ -d "$HOME/Desktop" ]; then
        printf '#!/bin/bash\nexec /bin/bash "$HOME/Library/Application Support/swlauncher-mac/install.sh" report\n' > "$BUTTON" &&
            chmod +x "$BUTTON"
    fi
}

# Same rules as src/redact.rs, plus the names of this Mac and its user.
redact() {
    # The kit's log is UTF-8; names are compared as bytes, then what is left is reduced to ASCII.
    SWL_HOME="$HOME" SWL_USER="$(id -un)" SWL_FULL="$(id -F 2>/dev/null)" \
    SWL_HOST="$(scutil --get LocalHostName 2>/dev/null)" SWL_NAME="$(scutil --get ComputerName 2>/dev/null)" \
    /usr/bin/perl -pe '
        s/\e\[[0-9;?]*[A-Za-z]//g; s/\r+\n/\n/; s/.*\r//;
        s/\Q$ENV{SWL_HOME}\E/~/g;
        for my $n (@ENV{qw(SWL_NAME SWL_HOST SWL_FULL SWL_USER)}) {
            s/(?<![A-Za-z0-9])\Q$n\E(?![A-Za-z0-9])/<name>/gi if defined $n && length($n) > 2;
        }
        s{(https?://[^/\s"\x27\\?#]+)([/?#][^\s"\x27\\]*)}{
            my ($h, $r) = ($1, $2); ($h =~ /3ds\.com/ || $r =~ /[?#;]/) ? "$h/..." : "$h$r"}ge;
        s/\b(TGT|ST|PGT)-[A-Za-z0-9._*-]+/<hidden>/g;
        s/\b(castgc\w*|cas|jsessionid|serverid|afs|password|ticket|token|username|x3ds_\w+)(\\?"?\s*[=:]\s*)(\\?"?)[^\s"\x27;,\\]+/$1$2<hidden>/gi;
        s/\b(OI|R)\d{8,}/$1<hidden>/gi;
        s{[A-Za-z0-9+_-]{40,}={0,2}}{
            my $t = $&; ($t !~ /\d/ || !grep { length($_) >= 24 } split /[-_]/, $t) ? $t : "<hidden>"}ge;
        s/[A-Za-z0-9._%+-]+\@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<email>/g;
        s/[^\t\n\x20-\x7e]//g; s/^~~~+/---/;
        $_ = substr($_, 0, 400) . " [cut]\n" if length($_) > 420;
    '
}

section() { # section TITLE BYTES FILE: the end of a file, redacted before it is cut
    [ -s "$3" ] || return 0
    printf '\n===== %s\n' "$1"
    tail -n 3000 "$3" | redact | tail -c "$2"
}

facts() {
    say "swlauncher $VERSION, kit $(cat "$ROOT/.swlauncher" 2>/dev/null || echo 'not downloaded'), $(date -u '+%Y-%m-%d %H:%M UTC')"
    say "$(sysctl -n machdep.cpu.brand_string), $(sysctl -n hw.model), macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
    say "memory $(( $(sysctl -n hw.memsize) / 1073741824 )) GB, $(sysctl -n vm.swapusage | sed 's/  */ /g'), free disk $(free_gb) GB"
    say "firefox: $([ -n "$FIREFOX" ] && firefox_version || echo none)"
    if has_rosetta; then say 'rosetta yes'; else say 'rosetta no'; fi
    say "developer tools: $(xcode-select -p 2>&1 | head -n 1)"
    if [ -x /opt/local/bin/port ]; then say "macports: $(/opt/local/bin/port version 2>&1 | head -n 1)"; else say 'macports: not installed'; fi
    if [ -d "$VOLUME" ]; then say "disk image: mounted, $(du -sh "$ROOT/swwine.sparsebundle" 2>/dev/null | cut -f1)"; else say 'disk image: not mounted'; fi
    ls -d "$VOLUME"/prefix-*/drive_c/Program\ Files/Dassault\ Systemes/* 2>/dev/null | sed 's/.*drive_c/installed: C:/'
    if [ -d "$APP" ]; then say 'mac app: created'; else say 'mac app: not created'; fi
    say "setup app: $(setup_version), fixes for Wine: $(fixes_version)"
    say 'running Windows programs:'
    ps -axo etime=,rss=,command= | grep -E '[A-Za-z]:\\|[w]ineserver' | awk '{print $1, int($2 / 1024) " MB", $3, $4, $5, $6}' | head -n 25
}

write_report() {
    mkdir -p "$MINE" && chmod 700 "$MINE"
    local file
    {
        say '~~~text'
        facts 2>&1 | redact
        section 'installer' 24000 "$LOG"
        # GitHub takes 65,536 characters, so the rest shares what is left, newest first.
        {
            while IFS= read -r file; do
                section "${file##*/}" 4000 "$file"
            done < <(find "$ROOT/logs" "$HOME/Library/Logs/SolidWorksWine" -type f -size +0 -name '*.log' \
                -exec stat -f '%m %N' {} + 2>/dev/null | sort -rn | cut -d' ' -f2-)
            # Crash reports carry ids of this Mac.
            find "$HOME/Library/Logs/DiagnosticReports" -type f -mtime -2 -name '*.ips' 2>/dev/null |
                grep -iE 'wine|sldworks|solidworks|catstart|swx' | tail -n 4 | while IFS= read -r file; do
                    printf '\n===== crash %s\n' "${file##*/}" | redact
                    head -c 60000 "$file" | grep -E '"(procName|procPath|captureTime|exception|termination|asi|type|signal|codes|indicator)"' |
                        sed -E 's/[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/<id>/g' | redact | head -n 25
                done
        } | head -c 32000
        printf '\n~~~\n'
    } > "$REPORT" 2>/dev/null
    chmod 600 "$REPORT"
}

report() {
    write_report
    local where
    where="$(cat "$MINE/reports" 2>/dev/null || echo andrewhughes86/swlauncher)"
    [ "${SWL_NO_OPEN:-0}" = 1 ] || LC_ALL=en_US.UTF-8 pbcopy < "$REPORT"
    say ''
    say 'A report is ready and copied. Names, emails and sign-in details it recognised were taken out.'
    say "You can read it first: $REPORT"
    if [ "$where" = andrewhughes86/swlauncher ]; then
        say 'The page that opens is PUBLIC. Read the report before you post it.'
    fi
    say 'In the browser page that opens: click in the big text box, press Command-V, then click Create.'
    [ "${SWL_NO_OPEN:-0}" = 1 ] && return 0
    ask 'Press Return to open the page, or type n and Return to stop.' || return 0
    open "https://github.com/$where/issues/new?title=Mac%20report%20$VERSION"
}

# Lines for the app: a name and its fields, separated by tabs. "\n" in a field is a new line there.
emit() {
    printf '@@sw'
    printf '\t%s' "$@"
    printf '\n'
}

answer() { # waits for the app; its window was closed when nothing comes
    local reply
    IFS= read -r reply || exit 130
    [ "$reply" != '@@quit' ] || exit 130
}

engine() {
    exec 2>&1
    if [ -d "$APP" ]; then update; return 0; fi
    say "swlauncher $VERSION, installer $KIT"
    emit stage check 'checking this Mac'
    check

    emit stage tools "checking Apple's tools"
    if ! xcode-select -p >/dev/null 2>&1; then
        xcode-select --install
        emit wait "Install Apple's Command Line Tools" 'macOS shows a window about the Command Line Tools. Click Install there and accept the terms.\n\nThis continues by itself when they are installed.' 'Waiting for macOS to finish' ''
        # The window can be closed without installing; Stop is the way out then.
        until xcode-select -p >/dev/null 2>&1 && xcrun --find clang >/dev/null 2>&1; do sleep 5; done
    fi
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] && ! has_rosetta; then
        emit message 'Agree and install' 'Install Rosetta' "SOLIDWORKS is made for Intel processors. Apple's Rosetta translates it for this Mac.\n\nInstalling it means you agree to Apple's licence, which is at https://www.apple.com/legal/sla/" '' ''
        answer
        emit stage tools 'installing Rosetta'
        /usr/sbin/softwareupdate --install-rosetta --agree-to-license || stop 'Rosetta could not be installed.'
        has_rosetta || stop 'Rosetta was installed but does not work yet. Restart the Mac, then try again.'
    fi

    emit stage download 'downloading the installer'
    download
    use_firefox
    PATH="/usr/bin:/bin:/usr/sbin:/sbin" LANG="${LANG:-en_US.UTF-8}" SW_INSTALLER_UI=app \
        exec caffeinate -i /bin/zsh "$ROOT/scripts/install-guided.sh"
}

# The commit that the test branch is at. Files of a commit never come from an old cache.
test_commit() {
    local branch commit
    branch="$(head -n 1 "$CHANNEL" 2>/dev/null)"
    case "$branch" in ''|*[!A-Za-z0-9._-]*) return 1 ;; esac
    commit="$(curl --proto '=https' -fsSL --max-time 20 -H 'Accept: application/vnd.github.sha' "https://api.github.com/repos/andrewhughes86/swlauncher/commits/$branch" 2>/dev/null)"
    case "$commit" in ''|*[!0-9a-f]*) commit="$branch" ;; esac
    printf '%s\n' "$commit"
}

test_version() { # test_version [COMMIT]: nothing when there is no test version for this Mac
    local commit="${1:-}" found
    [ -n "$commit" ] || commit="$(test_commit)" || return 0
    found="$(curl --proto '=https' -fsSL --max-time 20 "$SOURCE/$commit/mac/test-version" 2>/dev/null)" || return 0
    case "$found" in [0-9]*) case "$found" in *[!0-9.]*) ;; *) printf '%s\n' "$found" ;; esac ;; esac
}

build_app() { # build_app WORK: the test version, built on this Mac
    local commit file
    commit="$(test_commit)" || stop 'could not find the test version.'
    say 'Downloading and building the test version. This takes about a minute'
    xcrun --find swiftc > /dev/null 2>&1 || { rm -rf "$1"; stop "Apple's Command Line Tools are missing. Run  xcode-select --install  in Terminal first."; }
    mkdir "$1/source"
    curl --proto '=https' -fsSL --retry 2 -o "$1/source/files" "$SOURCE/$commit/mac/files" || { rm -rf "$1"; stop 'the download failed. Check the internet connection and run this again.'; }
    while IFS= read -r file; do
        case "$file" in ''|/*|*..*|*[!A-Za-z0-9._/-]*) rm -rf "$1"; stop 'the list of files is damaged.' ;; esac
        mkdir -p "$1/source/$(dirname "$file")"
        curl --proto '=https' -fsSL --retry 2 -o "$1/source/$file" "$SOURCE/$commit/$file" < /dev/null || { rm -rf "$1"; stop "could not download $file."; }
    done < "$1/source/files"
    if ! SWL_TEST_VERSION="$(test_version "$commit")" bash "$1/source/mac/build.sh" > "$MINE/build.log" 2>&1 < /dev/null; then
        rm -rf "$1"; stop "the test version could not be built, so nothing was changed. $(grep -m 1 'error:' "$MINE/build.log" | cut -c 1-300) Details: $MINE/build.log"
    fi
    mv "$1/source/dist-mac/SOLIDWORKS Setup.app" "$1/"
}

# Download the newest app into the folder WORK and check it. Deletes WORK if that fails.
fetch_app() { # fetch_app WORK
    if [ -n "$(test_version)" ]; then build_app "$1"; return; fi
    say 'Downloading SWLauncher'
    if ! curl --proto '=https' -fsSL --retry 3 -o "$1/SOLIDWORKS-Setup-mac.zip" "$RELEASE/SOLIDWORKS-Setup-mac.zip" ||
        ! curl --proto '=https' -fsSL --retry 3 -o "$1/SHA256SUMS" "$RELEASE/SHA256SUMS"; then
        rm -rf "$1"; stop 'the download failed. Check the internet connection and run this again.'
    fi
    if ! (cd "$1" && grep " SOLIDWORKS-Setup-mac.zip$" SHA256SUMS > sum && shasum -a 256 -c sum >/dev/null 2>&1 && ditto -xk SOLIDWORKS-Setup-mac.zip . &&
        codesign --verify --strict 'SOLIDWORKS Setup.app'); then
        rm -rf "$1"; stop 'the download is damaged. Run this again.'
    fi
}

latest() { # GitHub sends "latest" on to the page of the newest release; its address ends in the version
    local page
    page="$(test_version)"
    if [ -n "$page" ]; then say "$page"; return 0; fi
    page="$(curl --proto '=https' -fsSLI --retry 2 --max-time 20 -o /dev/null -w '%{url_effective}' "$RELEASES")" || return 1
    case "$page" in */tag/v[0-9]*) say "${page##*/tag/v}" ;; *) return 1 ;; esac
}

# The app reads READY and quits. Everything that can go wrong with the download has happened by then.
replace_app() { # replace_app PID
    case "${1:-}" in ''|*[!0-9]*) stop 'which app to wait for?' ;; esac
    mkdir -p "$MINE" "$HOME/Applications" && chmod 700 "$MINE" || stop "could not create $MINE."
    local work waited=0
    work="$(mktemp -d "$HOME/Applications/.swlauncher.XXXXXX")" || stop 'could not make a temporary folder.'
    fetch_app "$work"
    trap '' HUP PIPE
    say READY
    unset SWL_REPLACE # for the test on GitHub: "open" hands it on, and the new app would update itself once more
    exec >> "$LOG" 2>&1 < /dev/null
    chmod 600 "$LOG"
    while kill -0 "$1" 2>/dev/null; do
        waited=$((waited + 1))
        if [ "$waited" -gt 120 ]; then rm -rf "$work"; stop 'SWLauncher did not quit, so it was not updated.'; fi
        sleep 0.5
    done
    if [ -e "$SETUP" ] && ! mv "$SETUP" "$work/old.app"; then
        rm -rf "$work"; open "$SETUP" 2>/dev/null || open "$OLD_SETUP"; stop 'the old SWLauncher could not be moved away.'
    fi
    if ! mv "$work/SOLIDWORKS Setup.app" "$SETUP"; then
        [ ! -e "$work/old.app" ] || mv "$work/old.app" "$SETUP"
        open "$SETUP" 2>/dev/null || open "$OLD_SETUP"; stop 'the new SWLauncher could not be put in place. The old one is back.'
    fi
    rm -rf "$work"
    remove_old_setup
    say "Updated SWLauncher to $(setup_version)."
    for waited in 1 2 3 4 5; do # macOS can need a moment to notice that the old one is gone
        open "$SETUP" --args --updated && return 0
        sleep 1
    done
    stop 'the new SWLauncher did not open. Open it from the Applications folder in your home folder.'
}

# Files that curl fetches are not quarantined, so macOS opens the app without a developer signature.
get_app() {
    [ -d "$APP" ] || check # an installed SOLIDWORKS has used up some of the space that check asks for
    mkdir -p "$MINE" "$HOME/Applications" && chmod 700 "$MINE" || stop "could not create $MINE."
    [ -z "${SWL_REPORTS:-}" ] || say "$SWL_REPORTS" > "$MINE/reports"
    local running=''
    if pgrep -f "$OLD_SETUP/Contents/MacOS/" >/dev/null; then running="$OLD_SETUP"; fi
    if pgrep -f "$SETUP/Contents/MacOS/" >/dev/null; then running="$SETUP"; fi
    if [ -n "$running" ]; then open "$running"; versions; say 'SWLauncher is already open. Quit it and run this again to get the newest version.'; return 0; fi
    local work
    work="$(mktemp -d "$HOME/Applications/.swlauncher.XXXXXX")" || stop 'could not make a temporary folder.'
    fetch_app "$work"
    local old new
    old="$(setup_version)" new="$(plist_version "$work/SOLIDWORKS Setup.app")"
    versions "$new"
    # GitHub's "latest" link lags behind a new release for a few minutes.
    [ "$new" = "$VERSION" ] || [ -f "$CHANNEL" ] || say "Version $VERSION is not ready to download yet, so this is $new. Run this again later."
    rm -rf "$SETUP"
    mv "$work/SOLIDWORKS Setup.app" "$SETUP" || stop "could not create $SETUP."
    remove_old_setup
    rm -rf "$work"
    case "$old" in
        "$new") say "SWLauncher is up to date ($new)." ;;
        'not installed') say "Installed SWLauncher $new." ;;
        *) say "Updated SWLauncher: $old -> $new." ;;
    esac
    [ ! -d "$APP" ] || [ ! -f "$ROOT/.swlauncher" ] || [ -f "$FIXED" ] || say 'There are new fixes for Wine too: quit SOLIDWORKS and click Update in the window.'
    say 'Opening SWLauncher. From now on you find it in the Applications folder in your home folder.'
    [ "${SWL_NO_OPEN:-0}" = 1 ] || open "$SETUP"
}

install() {
    say "SOLIDWORKS for Makers on a Mac. swlauncher $VERSION"
    say ''
    [ -d "$APP" ] || check
    if [ -d "$APP" ]; then
        keep
        say ''
        say 'SOLIDWORKS is already installed. Open "SolidWorks" from the Applications folder in your home folder.'
        say 'If it does not work, double-click "Send SOLIDWORKS Report" on the desktop.'
        [ ! -f "$ROOT/.swlauncher" ] || [ -f "$FIXED" ] || say "There is an update: quit SOLIDWORKS, then run  bash \"$MINE/install.sh\" update"
        return 0
    fi
    cat <<'TEXT'

What this does:
  - puts everything in the folder SolidWorksMakerMac in your home folder
  - puts a "Send SOLIDWORKS Report" button on your desktop
  - installs Apple's Command Line Tools, Rosetta and MacPorts if they are missing
    (this is what your Mac password is for; you type it here and it does not show)
  - opens a separate Firefox window where you sign in and download the 3DEXPERIENCE Launcher
  - prepares Wine (20 to 40 minutes), then opens Firefox again: click Install next to SOLIDWORKS Design

If the vendor's installer lets you choose, take XWB, 3DEXPERIENCE SOLIDWORKS Professional.
Questions appear as small windows. Leave this Terminal window open and the Mac plugged in.

TEXT
    ask 'Press Return to start, or type n and Return to stop.' || { say 'Nothing was changed.'; return 0; }
    download
    use_firefox
    keep
    printf '\n##### %s %s\n' "$VERSION" "$(date -u '+%Y-%m-%d %H:%M UTC')" >> "$LOG"
    chmod 600 "$LOG"
    # The kit's own window keeps its log in memory only. "dialogs" prints it here, where it is saved.
    # Control-C stops the kit; this script goes on to the report.
    trap ':' INT
    PATH="/usr/bin:/bin:/usr/sbin:/sbin" LANG="${LANG:-en_US.UTF-8}" SW_INSTALLER_UI=dialogs \
        caffeinate -i /bin/zsh "$ROOT/scripts/install-guided.sh" 2>&1 | tee -ia "$LOG"
    local result=${PIPESTATUS[0]}
    trap - INT
    printf '##### ended with code %s\n' "$result" >> "$LOG"
    if [ "$result" = 0 ] && [ -d "$APP" ]; then
        say ''
        say 'Installed. If SOLIDWORKS does not open or misbehaves, double-click "Send SOLIDWORKS Report" on the desktop.'
        return 0
    fi
    say ''
    say "The installer stopped (code $result). Running the same command again reuses what is already prepared."
    report
    return 1
}

case "${1:-app}" in
    app) get_app ;;
    engine) engine ;;
    terminal) install ;;
    update) emit() { :; }; update ;;
    version|--version) versions ;;
    check) check ;;
    download) check; download; say "Unpacked in $ROOT" ;;
    latest) latest || stop 'could not reach GitHub. Check the internet connection.' ;;
    replace-app) replace_app "${2:-}" ;;
    force-quit) force_quit ;;
    record) record ;;
    report) [ "$(uname -s)" = Darwin ] || stop 'this script is for macOS.'; report ;;
    *) say 'Usage: install.sh [terminal|update|version|check|download|force-quit|report]'; exit 2 ;;
esac
