# Maya® XWayland GLX Fix

Wayland/XWayland + NVIDIA® GLX workaround for Autodesk® Maya® 2024-2027. This makes Maya run correctly on Wayland through the XWayland compatibility layer.

## What this fixes

- Viewport 2.0 not rendering properly (black viewport on Maya ≥ 2025)
- Graph Editor and Arnold RenderView freezing after a few interactions (Maya ≥ 2024)

## Install

Requires a C compiler and GL/X11 headers. Then run:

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

Tested with Maya 2025.3.3 and 2024.2.4 on KDE Plasma Wayland + XWayland, NVIDIA 620.85.02.

## License

[MIT](LICENSE)
