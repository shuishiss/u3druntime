# u3druntime

Author: `shuishiss` (`shuicaishiss@gmail.com`)

Universal non-jailbreak iOS Unity3D (IL2CPP) in-game runtime inspector, camera matrix probe, ESP overlay, and memory dumper (`@rpath/u3druntime.dylib`, `arm64`, zero Substrate dependency).

## Disclaimer

仅供交流学习，请在 24 小时内删除。
This project is intended strictly for technical research and educational purposes. Remove any binaries or copies within 24 hours.

## Features

- **Zero-Substrate & Non-Jailbreak Ready**: Built with `u3druntime_USE_SUBSTRATE = 0` and `-Wl,-install_name,@rpath/u3druntime.dylib` (`arm64`, iOS 13.0+). Ready for direct IPA injection and re-signing.
- **IL2CPP Runtime Inspection & Dump**:
  - Enumerates loaded assemblies, classes, fields (with live offsets), methods (with VA/RVA and slot pointers), properties, and built-in/custom `icall` targets.
  - Reads live static fields (safely skipping TLS statics) and exports `dump_runtime.cs`, `script_runtime.json`, `camera_snapshot.json`, `scene_objects.txt`, and `summary.txt` via the iOS Share Sheet.
- **Camera Matrix & World-to-Screen Projection**:
  - Probes active Unity cameras (`Camera.main`, `Camera.current`, `allCameras`), extracts `worldToCameraMatrix`, `projectionMatrix`, FOV, clip planes, and camera transforms.
  - Includes icall-first fast matrix refresh and homogeneous near-plane AABB clipping for accurate 2D/3D projection.
- **Scene Explorer & In-Game Overlay**:
  - Incremental budgeted renderer discovery and live memory field inspection (`vm_read_overwrite`).
  - Supports interactive memory write, field value freeze, Snapshot A/B diffing, 0-arg static method invoke, `Time.timeScale` control, and overlay tools (`方框`, `骨骼`, `射线`, `自瞄`, `追踪`, `范围`).
- **Customizable UI & Dual-Runtime Bridge**:
  - Supports custom floating icon and panel background import (Photo Library via weak-linked `PHPickerViewController`, Files, or Pasteboard), adjustable opacity, and reset to default.
  - Automatically integrates with `jsruntime` (`JSBridgeCore` / `JSScriptLoader`) when co-injected, allowing one-click JS Hook generation from inspected C# methods.

## Project Structure

- `Tweak.x`: Constructor entry point (`U3D_DUMP_DELAY_SECONDS = 10.0`) installing the overlay window.
- `IL2CPPRuntimeAPI.h`: Dynamic IL2CPP symbol/API resolver, thread attach/detach depth guard, and safe memory read/write wrappers.
- `U3DCameraProbe.h` / `U3DCameraProbe.mm`: Camera enumeration, matrix probing, clip-space projection, aim assist, and raycast redirection hooks.
- `U3DSceneProbe.h` / `U3DSceneProbe.mm`: Scene object scanning, incremental renderer probing, Humanoid/name-based skeleton extraction, field read/write, and method invocation.
- `U3DDumper.h` / `U3DDumper.mm`: Coordinated snapshot capture, C# / JSON export generators, and main-thread dispatch wrapper.
- `U3DOverlayUI.h` / `U3DOverlayUI.mm`: Passthrough floating window, CADisplayLink ESP renderer, inspector tabs, custom image picker, and JS bridge UI.

## Build Requirements

- macOS with Xcode command line tools (iOS SDK)
- [Theos](https://theos.dev/)

## Build Instructions

```bash
export THEOS=/path/to/theos
make clean
make DEBUG=0 -j4
```

The compiled dynamic library is generated at:

```text
.theos/obj/u3druntime.dylib
```

Verify linkage:

```bash
otool -L .theos/obj/u3druntime.dylib
```

`PhotosUI` and `UniformTypeIdentifiers` are weak-linked (`-weak_framework`) so the dylib remains compatible down to iOS 13.0 and does not require photo usage description keys when using the system out-of-process picker on iOS 14+.

## Git Setup & Push Reference

```bash
git init -b main
git config user.name "shuishiss"
git config user.email "shuicaishiss@gmail.com"
git add .
git commit -m "Initial commit: u3druntime"
git remote add origin https://github.com/shuishiss/u3druntime.git
git push -u origin main
```

## License

Released under the [MIT License](LICENSE).
