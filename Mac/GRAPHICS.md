# Graphics runtime and packaging on Apple Silicon

What the ReXGlue 0.13.0 runtime offers for high resolution output on macOS, checked with the synthetic program from `Tools/make_test_xex.py` only. No game files were used, so nothing here says how any real title looks or performs.

Checked on 2026-12-04 on an Apple M5 Pro (MoltenVK 1.4.2, Metal Shading Language 4.0). Every run was headless (`--ui.driver=none --kernel.headless=true`), so no window, swap chain or present was involved.

## Commands

```sh
./Mac/build.sh probe-gpu           # builds build/macos/probe and runs the Vulkan probe
./Mac/graphics-probe.sh            # scale, video mode and MoltenVK checks against the build
./Mac/package.sh                   # build/macos/package/testgame.app
./Mac/graphics-probe.sh package    # the same checks against the app bundle
```

`graphics-probe.sh` writes logs and `settings.txt` (every `gpu.*` and `ui.*` setting) under `build/macos/graphics-probe/`. It fails unless every run prints `Title exited: normal_exit`.

The host template (`Mac/main.cpp.in`) prints one line at launch, for example:

```
Graphics driver: vulkan, resolution scale 2x2, vsync on, frame limit 0, vblank rate 0, video mode 1280x720@60, resolution ''
```

Passing `--graphics-settings` also prints every `gpu.*` and `ui.*` setting with its value, where the value came from, and its limits.

## Settings that matter for 4K/60

Settings come from the command line (`--gpu.vsync=false`), the environment (`REX_GPU_RESOLUTION_SCALE_X=3`) or `{app.root}/<name>.toml`. The full list is in `settings.txt`.

| Setting | Default | Limits | Notes |
|---|---|---|---|
| `gpu.resolution_scale_x`, `_y` | 1 | 1..8, restart | Draw resolution scale per axis |
| `ui.video_mode_width`, `_height` | 1280x720 | 640..4095, 480..4095, restart | The video mode the title sees |
| `ui.video_mode_refresh_rate` | 60 | 24..240, restart | Refresh rate the title sees |
| `ui.resolution` | empty | `WxH` or a preset | Presets in `librexui`: 540p, 720p, 900p, 1080p, 1440p, 1800p, 2160p |
| `gpu.vsync` | true | | Wait for vblank when presenting |
| `gpu.frame_limit` | 0 | 0..1000 | Most presents per second, 0 for no limit |
| `gpu.vblank_rate` | 0 | 0..1000 | Guest vblank rate, 0 follows the video mode |
| `gpu.vulkan.allow_present_mode_mailbox`, `_immediate`, `_fifo_relaxed` | true | | Present mode choice |
| `gpu.xenos.swap_post_effect` | none | none, fxaa, fxaa_extreme | Built-in post effect at swap |
| `gpu.xenos.readback_resolve` | none | none, fast, some, full | CPU readback of resolves |
| `gpu.xenos.readback_memexport`, `_fast` | true | | CPU readback of memexport |
| `gpu.xenos.present_letterbox`, `present_aspect` | true, empty | | Aspect handling at present |
| `gpu.xenos.texture_cache_memory_limit_soft`, `_hard` | 384, 768 MB | 64..4096, 128..8192 | Texture cache budget |
| `gpu.xenos.async_shader_compilation`, `store_shaders` | true | | Pipeline stutter control |
| `gpu.vulkan.render_target_path` | empty | fbo, fsi | Empty picks host framebuffers |

For a title that renders 1280x720, a scale of 3 gives 3840x2160 render targets. Whether a given title renders 720p, accepts a 3840x2160 video mode or keeps 60 fps is unknown until an owned title runs.

## Results

Resolution scale, from `./Mac/graphics-probe.sh` (build and package give the same lines):

| Requested | Logged | Outcome |
|---|---|---|
| 1 | `Graphics driver: vulkan, resolution scale 1x1, ...` | `Title exited: normal_exit` |
| 2 to 7, and 2x1 | `Vulkan draw resolution scaling is experimental and may not affect all titles correctly` | Accepted, `normal_exit` |
| 8 | `The requested draw resolution scale is not supported by the emulator, reducing to 7x7` | Driver clamps to 7x7 on this device, `normal_exit` |
| 0 | `gpu.resolution_scale_x: '0' is below 1, so it is ignored` | Stays 1x1, `normal_exit` |
| 9 | `gpu.resolution_scale_x: '9' is above 8, so it is ignored` | Stays 1x1, `normal_exit` |

The setting allows 1..8, but the Vulkan driver caps the effective scale. Its reason for 7 was not traced. The synthetic program draws nothing, so these runs prove that the backend starts at each scale, not that scaled rendering is correct.

Video mode: `--ui.video_mode_width=3840 --ui.video_mode_height=2160` gives `video mode 3840x2160@60` and `normal_exit`. `--ui.video_mode_width=4096` logs `ui.video_mode_width: '4096' is above 4095, so it is ignored`. `--ui.resolution=3840x2160` and even `--ui.resolution=banana` are stored as given, with no warning, while the video mode stays `1280x720`. The UI driver applies this setting, and with `ui.driver=none` it never runs.

MoltenVK:

- `[mvk-info] MoltenVK version 1.4.2, supporting Vulkan version 1.4.357.` and `The following 154 Vulkan extensions are supported`, including `VK_EXT_metal_objects v2`, `VK_EXT_external_memory_metal v1`, `VK_KHR_present_wait v1`, `VK_KHR_present_id v1`, `VK_GOOGLE_display_timing v1`, `VK_EXT_hdr_metadata v3` and `VK_EXT_swapchain_colorspace v5`.
- The runtime's device enables only five: `VK_KHR_portability_subset`, `VK_EXT_fragment_shader_interlock`, `VK_EXT_memory_budget`, `VK_EXT_robustness2`, `VK_EXT_shader_stencil_export`. Headless runs create no swap chain.
- `Vulkan geometryShader is not supported by the device. Primitive fallback conversion/expansion paths will be used`. `--gpu.vulkan.require_geometry_shader=false --gpu.vulkan.require_fill_mode_non_solid=false` are required.
- `MVK_CONFIG_*` variables reach MoltenVK. `MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS=0` changes `Descriptor sets binding resources using Metal3 argument buffers.` to `... using discrete resource indexes.` The library reads 44 of them, including `MVK_CONFIG_SWAPCHAIN_MIN_MAG_FILTER_USE_NEAREST`, `MVK_CONFIG_PREFILL_METAL_COMMAND_BUFFERS`, `MVK_CONFIG_SYNCHRONOUS_QUEUE_SUBMITS`, `MVK_CONFIG_USE_MTLHEAP`, `MVK_CONFIG_FAST_MATH_ENABLED`, `MVK_CONFIG_PERFORMANCE_TRACKING` and `MVK_CONFIG_AUTO_GPU_CAPTURE_SCOPE`. Only argument buffers were tested.

## MetalFX

MetalFX is not in the SDK: no header, setting or library mentions MetalFX or `MTLFX`, and the Vulkan driver does not link Metal. The scaling the SDK offers is the draw resolution scale, then the presenter's own scale to the window, with optional FXAA (`gpu.xenos.swap_post_effect`).

A MetalFX upscaler would need:

1. The final guest output image before it is scaled to the window. Today it stays inside the Vulkan driver's presenter. `IGraphicsDriver` exposes only `BeginPresent` ("drawing the latest title frame, scaled to the window, into the next swap chain image"), `EndPresent` and overlay rendering. This needs an SDK change, such as a present hook that hands over the source image and a destination.
2. `VK_EXT_metal_objects` enabled on the runtime's device. MoltenVK offers it, but the device does not enable it. The source and destination images are created with `VkExportMetalObjectCreateInfoEXT`, then `vkExportMetalObjectsEXT` returns their `MTLTexture`s, the `MTLCommandQueue` and the `MTLSharedEvent`s to order Metal work against Vulkan work (semaphores already use `MTLEvent`).
3. `MTLFXSpatialScaler`, which takes colour only. `MTLFXTemporalScaler` needs depth, motion vectors and jitter, which the emulated Xenos path does not produce.
4. Or the direct Metal renderer in `Documentation/METAL_RENDERER_PLAN.md`. `IGraphicsSystem` documents that a project that presents itself calls `ReportFrame`, which leaves the whole present, MetalFX included, to project code.

Without MetalFX, a draw resolution scale of 3 renders at 4K natively, at the full GPU cost.

## Packaging

`Mac/package.sh [probe | /path/to/built/executable]` builds `build/macos/package/<name>.app` from a built host and its runtime libraries only. It never copies `title.game_root` content, logs or caches.

```
Contents/MacOS/<name>                                 rpath @executable_path/../Frameworks
Contents/Frameworks/lib*.dylib, libMoltenVK.dylib     install names @rpath/<file>, rpath @loader_path
Contents/lib/libvulkan.1.dylib                        where the Vulkan driver looks for a loader in a bundle
Contents/Resources/vulkan/icd.d/MoltenVK_icd.json     library_path ../../../Frameworks/libMoltenVK.dylib
```

Universal libraries are thinned to arm64, each library is ad-hoc signed (`codesign -s -`), and so is the bundle. Results:

- `codesign --verify --deep --strict --verbose=2`: `valid on disk`, `satisfies its Designated Requirement`, also for a `ditto` copy in another folder and after running it.
- `otool -L Contents/MacOS/testgame` lists only `@rpath/librex*.dylib` and `/usr/lib` entries. The script stops if any reference is outside `@rpath`, `/usr/lib` or `/System/Library`, or any `@rpath` reference is missing from `Frameworks`.
- Run from `/tmp`, the moved copy logs `Loaded Vulkan runtime from .../package-moved/testgame.app/Contents/lib/libvulkan.1.dylib`, `Using "Apple M5 Pro" with driver: ".../package-moved/testgame.app/Contents/Frameworks/libMoltenVK.dylib"` and `Title exited: normal_exit`.
- The first layout put the loader in `Frameworks`, and the driver loaded `/opt/homebrew/lib/libvulkan.1.dylib` instead. `Contents/lib` fixes that.
- Writable files go to `~/Library/Application Support/<name>/` (`logs/`, `user/cache/shaders/`), because the SDK detects the bundle (`IsPackagedApp`). Checked with `HOME` pointed at `build/macos/package-moved/home`. The bundle is never written to.

## Not verified

- Anything windowed: swap chain creation, present modes, vsync, `gpu.frame_limit`, frame pacing, Retina scaling, fullscreen, `ui.resolution` presets, and how the presented image is scaled to the window. All runs were headless. `--ui.driver=sdl3 --ui.sdl.video_driver=dummy` (SDL's display-less driver, setting found in `librexui-sdl3`) might cover `ui.resolution` without a window, but was not run.
- Correct scaled rendering, frame rate and GPU memory at any scale, and whether 4K/60 is reachable. They need an owned title. `IGraphicsSystem::GetFrameStats` (fps, frame time) is the API for measuring it.
- Why the Vulkan driver caps the scale at 7x7 on this device.
- Launching the `.app` from Finder or with `open`, Gatekeeper on another Mac (ad-hoc signatures are not notarized), and distribution signing.
- Every `MVK_CONFIG_*` variable besides `MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS`.
