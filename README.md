# qt-zephyr-port

The Zephyr layer of the Qt 6 port to Zephyr RTOS.

The Qt sources are in [qt6-for-zephyr](https://github.com/signal-slot/qt6-for-zephyr)
and its module forks. They hold only the support for Zephyr as an operating
system and name no board.

## Get the Qt sources

Each Qt release with Zephyr support has a tag with Qt's own name for the
release: `v6.12.1` is Qt's `v6.12.1` plus the commits of the port. A tag
never moves. Take a tag:

```sh
git clone -b v6.12.1 https://github.com/signal-slot/qt6-for-zephyr.git
cd qt6-for-zephyr
git submodule update --init --depth 1 qtbase qtdeclarative qtshadertools qtsvg
```

Add the other modules you need (`qtquick3d`, ...) to the last command.

The branches are for people who change the port, and they are run as Qt
runs its own. Each is a branch Qt has, plus the port commits: `dev`, and
the branches Qt still supports (`6.13`, `6.12`, `6.8`). A change lands on
`dev` first and is picked to the supported branches (a backport); a
release tag is made from its branch.

## What is here

Everything that names a board is in this repository:

| Path | What it is |
|---|---|
| `zephyr/`, `cmake/`, `src/` | The Zephyr module (`CONFIG_QT`): links the Qt archives into a Zephyr application, display and touch glue |
| `qt-app/` | The Zephyr application that wraps an unmodified Qt application (`-DQT_APP_DIR=...`), with one configuration per board in `qt-app/boards/` |
| `build-qt-zephyr-*.sh` | Stage 1: cross-build Qt as static archives, one script per target |
| `tools/` | Checks and per-board build wrappers |
| `examples/` | Small Qt applications and the RT1170 firmware examples |
| `docs/` | Per-board notes |

## The two stages

1. **Stage 1** builds Qt as static archives without Zephyr's headers
   (`build-qt-zephyr-<target>.sh`). It needs a host Qt for `moc`, `rcc`,
   `syncqt` and the other tools, built from the same Qt sources: the same
   version number is not enough on a branch, whose tools change while its
   number stays.
2. **Stage 2** is an ordinary Zephyr build of `qt-app/` with this repository
   as a module. It compiles the few Qt files that need Zephyr's headers and
   links the Stage 1 archives.

Both stages take the Qt checkout as `QT_SOURCE_DIR`.

## Start on native_sim

`native_sim` runs Zephyr and Qt as one Linux process. It needs no hardware,
so it is the first place to try a change. Boards come after it.

```sh
export QT_SOURCE_DIR=/path/to/qt6-for-zephyr     # the checkout from above
export QT_HOST_PATH=/path/to/host-qt             # built from the same sources
export ZEPHYR_BASE=/path/to/zephyr
export PREFIX=/path/to/qt-zephyr-native-sim

./build-qt-zephyr-native-sim.sh                  # Stage 1

QT_ZEPHYR_PREFIX=$PREFIX tools/check-native-sim.sh   # Stage 2, run, compare pixels
```

`tools/check.sh` does all of it from a clone of this repository alone: it
fetches qt6-for-zephyr (`QT_BRANCH`: `dev` by default, or another branch, or a tag) into `Q6Z_WORK`, runs
Stage 1 and then the check. It builds the host Qt itself, from the same
sources, and keeps it for the next run with the same sources. It is the gate
a change must pass, and it has steps (`sources`, `host`, `configure`,
`build`, `stage1`, `native-sim`) for callers that may not run one command
for 15 minutes. For a change in a Qt fork,
`QT_MODULE_DIRS="qtbase=/path/to/checkout"` copies that checkout, with what
is not committed yet, into the place of the submodule; run `sources` again
after a change.

`tools/check-native-sim.sh` builds two examples, `examples/quick-min` (Qt
Quick) and `examples/widgets-min` (Qt Widgets, QPainter), runs each under a
private Xvfb display and compares six pixels with what the example draws.
The expected pixels are in `examples/<name>/pixels.txt`, one
`x,y colour description` per line. It prints one line per point and PASS or
FAIL per example, and exits 0 only when every point of both examples
matches. It needs SDL2 development files, Xvfb and ImageMagick.

To run an application of your own in a window:

```sh
export QT_ZEPHYR_PREFIX=$PREFIX
west build -b native_sim/native/64 qt-app -- \
    -DZEPHYR_EXTRA_MODULES=$PWD -DQT_APP_DIR=/path/to/your/qt-app
./build/zephyr/zephyr.exe
```

Outside a west workspace, call `cmake` directly and pass
`-DZEPHYR_MODULES=$PWD`: Zephyr reads `ZEPHYR_EXTRA_MODULES` only inside a
workspace.

Every link is strict, on native_sim and on the boards: a missing symbol is
a link error. Code that nothing reaches is dropped by `--gc-sections` before
the check, so only symbols the firmware can call must exist.

## Boards

| Target | Stage 1 | Notes |
|---|---|---|
| native_sim (x86_64) | `build-qt-zephyr-native-sim.sh` | raster, SDL display |
| NXP MIMXRT1170-EVKB (Cortex-M7) | `build-qt-zephyr-rt1170.sh` | raster |
| Toradex Verdin AM62P (Cortex-A53) | `build-qt-zephyr-am62p.sh` | OpenGL ES through YakoGL, see `docs/qt-yakogl-am62p.md` |
| Raspberry Pi 4 (Cortex-A72) | `build-qt-zephyr-rpi4.sh` | raster, or OpenGL ES with `WITH_GL=1`; threads with `WITH_THREADS=1` |
| QEMU, two Cortex-A53 (`qemu_cortex_a53/qemu_cortex_a53/smp`) | `build-qt-zephyr-rpi4.sh` | Qt Core only (no display); `tools/check-qemu-threads.sh` |

## Threads

Stage 1 builds Qt without threads (`FEATURE_thread=OFF`) by default: the
Zephyr SDK's libstdc++ has none. With a toolchain built by
`tools/toolchain-threads/build.sh`, `build-qt-zephyr-rpi4.sh` with
`WITH_THREADS=1` and `CONFIG_QT_THREAD=y` give `QThread` on Zephyr's
threads; see `docs/qt-threads.md`.
