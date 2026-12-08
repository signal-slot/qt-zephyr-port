/*
 * Stage 1 compiles QMutex (qmutex_unix.cpp) and QWaitCondition
 * (qwaitcondition_unix.cpp) without Zephyr's headers, against the
 * stand-ins in qtbase/mkspecs/zephyr-aarch64-g++/stage1-shim/ (WITH_THREADS=1
 * in build-qt-zephyr-rpi4.sh, CONFIG_QT_THREAD=y).  This file
 * checks them against the Zephyr being linked, so a layout change fails
 * the build instead of corrupting memory at run time.  It has no code.
 */
#include <zephyr/kernel.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdalign.h>

/* stage1-shim/semaphore.h: an opaque 96-byte, 8-byte-aligned sem_t. */
BUILD_ASSERT(sizeof(sem_t) <= 96, "Stage 1 sem_t is smaller than Zephyr's");
BUILD_ASSERT(alignof(sem_t) <= 8, "Stage 1 sem_t is less aligned than Zephyr's");

/* stage1-shim/pthread.h: Zephyr's types, copied. */
BUILD_ASSERT(sizeof(pthread_t) == 4);
BUILD_ASSERT(sizeof(pthread_mutex_t) == 4);
BUILD_ASSERT(sizeof(pthread_cond_t) == 4);
BUILD_ASSERT(sizeof(pthread_condattr_t) == sizeof(clockid_t));
