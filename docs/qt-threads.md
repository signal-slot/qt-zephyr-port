# Threads: QThread on Zephyr

A Qt built with `FEATURE_thread=ON` runs `QThread` on Zephyr's own threads
(`k_thread`), with `QMutex`, `QWaitCondition` and queued signals between
threads. Tried on AArch64 only: QEMU with two Cortex-A53 cores, using the
Stage 1 of the Raspberry Pi 4 (`build-qt-zephyr-rpi4.sh`).

## Build

1. A toolchain whose libstdc++ has threads. The Zephyr SDK builds libstdc++
   without them (`Thread model: single`), and QtCore with threads needs
   `std::mutex` and friends. `tools/toolchain-threads/build.sh` builds the
   SDK's AArch64 gcc 14.3.0 again with `--enable-threads=c11`, so that
   libstdc++'s threads run on Zephyr's C11 threads:

   ```sh
   OUT=$HOME/zephyr-sdk-1.0.1-c11-threads tools/toolchain-threads/build.sh
   ```

2. Stage 1 with that toolchain:

   ```sh
   ZEPHYR_SDK_INSTALL_DIR=$HOME/zephyr-sdk-1.0.1-c11-threads WITH_THREADS=1 \
       ./build-qt-zephyr-rpi4.sh
   ```

3. Stage 2 with `CONFIG_QT_THREAD=y`, again with `ZEPHYR_SDK_INSTALL_DIR`
   set to the toolchain. The option turns on what QThread needs (POSIX
   threads and semaphores, dynamic threads, thread-local storage, C11
   threads) and raises Zephyr's pools of POSIX mutexes and condition
   variables to 128 (see below). The configure fails when the option and
   the Stage 1 install disagree.

`tools/check-qemu-threads.sh` builds `examples/qthread-min` for
`qemu_cortex_a53/qemu_cortex_a53/smp` and runs it several times.

## How it works

- `QThread` is qtbase's `qthread_zephyr.cpp`. It needs `<zephyr/kernel.h>`,
  so the module builds it in Stage 2, like the event dispatcher. Every
  thread gets its own `QEventDispatcherZephyr`; window-system events are
  delivered on the main thread only.
- Stacks come from `k_thread_stack_alloc()`: the dynamic thread pool, then
  the kernel heap. `CONFIG_QT_THREAD_STACK_SIZE` (64 KiB) is the size when
  the application did not call `QThread::setStackSize()`. A thread cannot
  free its own stack: when it ends, it queues itself, and the system work
  queue, and every `QThread::start()` before it allocates, join it and free
  the stack.
- `QMutex` and `QWaitCondition` are Qt's Unix ones, on Zephyr's POSIX
  semaphores, mutexes and condition variables, which work on any thread.
  Stage 1 compiles them against stand-ins for `<pthread.h>` and
  `<semaphore.h>`; `src/qzephyr_thread_abi_check.c` checks those against the
  Zephyr being linked.

QThread does not use Zephyr's `pthread_create()`. `pthread_cleanup_push()`
and `pthread_setspecific()` need a thread made by `pthread_create()`; on the
main thread or a `k_thread`, the first dereferences NULL and the second
fails, and `QThread::wait()` from the main thread called the first.

## Zephyr's POSIX pools

libstdc++'s `std::mutex` and `std::condition_variable` are Zephyr POSIX
objects too (through C11 threads), so Qt and libstdc++ share
`CONFIG_MAX_PTHREAD_MUTEX_COUNT` and `CONFIG_MAX_PTHREAD_COND_COUNT`
(Zephyr's default: 5 each). The first contended `QReadWriteLock` makes 16
private objects at once, each with two condition variables and a mutex, and
Qt never frees them: 32 condition variables and 16 mutexes. Whether it is
contended depends on timing; with both pools at 32, the QEMU test failed
about one run in three (`QWaitCondition: cv init failure (Not enough
space)`, or a hang), while the runs that passed used at most 13 condition
variables. `CONFIG_QT_THREAD` sets both pools to 128, and the module refuses
fewer than 64.

## Limits

- A `k_thread` that Qt adopted (one not started by `QThread` that uses Qt
  objects) keeps its `QThreadData` until the program ends: Zephyr has no
  hook for the end of a thread.
- `QThread::terminate()` aborts the thread at once (`k_thread_abort()`) and
  runs the cleanup for it; `setTerminationEnabled()` has no effect.
- Priorities step from `CONFIG_MAIN_THREAD_PRIORITY` and are clamped to the
  preemptible range; with the default 0, every priority above
  `NormalPriority` is 0.
- Only the Raspberry Pi 4 script has `WITH_THREADS`. With it, Qt Gui, Qt
  Widgets, Qt Qml, Qt Quick and Qt Svg build (the script does not build
  QtNetwork), but only Qt Core was run, on QEMU (`tools/check-qemu-threads.sh`).
