# Maya® XWayland GLX Fix

Wayland/XWayland + NVIDIA® GLX workaround for Autodesk® Maya® 2024-2027. This makes Maya run correctly on Wayland through the XWayland compatibility layer.

> This fix is not distro-specific, it should work for RHEL/Rocky/Fedora/Arch.

> Guide for installing Autodesk Maya on CachyOS or Arch Linux distribution: https://zspfx.com/blog/installing-maya-on-cachyos

![Maya 2025, 2026, and 2027 running on Wayland](docs/maya-wayland.png)

## What this fixes

- Viewport 2.0 not rendering properly (black viewport on Maya ≥ 2025)
- Graph Editor and Arnold RenderView freezing after a few interactions (Maya ≥ 2024)
- Viewport latency & input lag (reduced input latency 40~60ms -> 10-20ms) (Maya ≥ 2024)

[▶ Watch latency comparison video (Mesa -> ours -> ours with low latency)](https://cdn.zspfx.com/maya-fix-latency-test.webm)

## Install

Make sure you already got Maya installed and license activated on X11 first, then log into Wayland and run the installation script.

Requires a C compiler and GL/X11 headers.

```sh
git clone https://github.com/ZSPFX/maya-xwayland-fix.git

# interactive user-level installer
./install.sh
```

![Maya XWayland Fix installer](docs/installer.png)

## What the installer does

- Finds installed Maya versions and asks which ones to enable.
- Compiles the GLX preload library locally and installs it under
  `~/.local/share/maya-xwayland-fix/`.
- Creates `~/.local/bin/maya<version>` launchers that load the library only in
  Wayland sessions.
- Asks whether to enable low-latency viewport mode (sets
  `__GL_SYNC_TO_VBLANK=0` to remove GLX vblank sync; default yes).
- Optionally points application-menu entries at those launchers and backs up any
  user files it replaces.
- Optionally adds `~/.local/bin` to your shell startup file if needed.

To remove the fix:

```sh
./uninstall.sh
```

## Pipeline Maya launchers

Direct calls to `/usr/autodesk/maya20xx/bin/maya` will bypass the preload library. Set this in your pipeline's Maya launch environment:

```sh
LD_PRELOAD=$HOME/.local/share/maya-xwayland-fix/libmaya-xwayland-fix.so${LD_PRELOAD:+:$LD_PRELOAD}
```

You can't set `LD_PRELOAD` in Maya.env because Maya reads it after GLX has already been initialized.

## FAQ

### Why not just use Mesa as a driver?

Mesa workaround (`__GLX_VENDOR_LIBRARY_NAME=mesa`) do work as a fallback but there's too much overheads and points of failures:

```text
Maya -> GLX -> Mesa GLX -> Zink (Gallium) -> Vulkan -> NVIDIA
```

Though Mesa 26.3 has become much more stable than when I first tried it and it no longer has issue with black Arnold RenderView. I still saw issues with input lag, resized window artifacts, more VRAM usage, allocation-error spam, and degraded Viewport performance in some cases.

This fix focuses on the root cause itself while the driver stay on native with Nvidia:

```text
Maya -> GLX -> NVIDIA OpenGL driver
```

It only applies to the GLX/OpenGL initialization process itself so there's no per-frame overhead or hacky background intervals. This way Maya can stay stable and fast.

### So what was the root cause for some UI not rendering?

Because of the recent Qt 6 migration in Maya 2025 and newer versions, Maya creates its viewport window through Qt 6, which picks a GLX visual with no stencil buffer and no MSAA. It then creates its own internal
viewport context with a raw GLX request asking for stencil = 8 and 4x MSAA. Those two do not match.

Under XWayland + NVIDIA, `glXMakeCurrent()` rejects the mismatched context and returns failure, which Maya silently ignores and renders into the wrong context instead.

This shim (C library code) makes Maya's raw `glXChooseVisual()` request match Qt's window by removing the stencil/MSAA requirements only for Qt 6, not applied to Qt 5, such as Maya 2024.

### What about the freezing?

Graph Editor and Arnold RenderView are floating Qt GL windows. Qt asks `glXChooseFBConfig()` for an ARGB surface without requesting double buffering, so it gets a single-buffered config first. Maya keeps calling
`glXSwapBuffers()` on that drawable, but under XWayland + NVIDIA the new frames stop being presented so the window freezes on the last frame...

The shim filters `glXChooseFBConfig()` to return double-buffered configs for window surfaces unless single buffering is explicitly requested, so swaps present normally.

---

Tested with Maya 2025.3.3 and 2024.2.4 on KDE Plasma Wayland + XWayland, NVIDIA 620.85.02.

## License

[MIT](LICENSE)
