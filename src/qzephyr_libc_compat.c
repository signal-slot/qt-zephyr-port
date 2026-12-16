/*
 * Weak libc fallbacks for Qt code the port links but never runs usefully.
 *
 * Qt Quick 3D's asset importer plugin (Assimp and its zip reader) is pulled in
 * by examples that import QtQuick3D.AssetUtils or bring a runtime-loaded model.
 * It calls the LFS stdio entry points (fopen64, fseeko64, ftello64), chdir, and
 * QFileDialog's tilde expansion calls getpwnam. picolibc on this target has
 * none of them. Stage 2 links with --unresolved-symbols=ignore-all, but an
 * undefined function still fails the link on AArch64 ("relocation truncated
 * to fit: R_AARCH64_CALL26"): address 0 is out of branch range of the image.
 * The 64-bit variants map to the plain calls (off_t is 64-bit here); the
 * others report failure. All weak, so a libc that has them wins.
 *
 * fseeko() and ftello() are POSIX: a libc compiled as strict ISO C (native_sim
 * builds this with the host's glibc and -std=c17) declares them only when
 * asked to, and GCC 14 and later stop at a call to an undeclared function.
 *
 * lstat() is called by QtCore itself on Qt's dev branch, in
 * QFileSystemEngine::fillMetaData(), since upstream stopped including the
 * mkspec's qplatformdefs.h (qtbase 443c58d6a62, 2026-12-08), which had mapped
 * QT_LSTAT to stat(). picolibc, newlib and Zephyr's <sys/stat.h> declare it;
 * Zephyr's POSIX layer (subsys/portability/posix/options/fs.c in Zephyr 4.5)
 * does not build it, and a strict link stops at it. Zephyr's file systems
 * have no symbolic links, so lstat() is stat(). It is built for picolibc and
 * newlib only: native_sim links the host's C library, which has lstat(), and
 * a weak definition in the executable would still take the place of the
 * shared library's.
 */
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#include <errno.h>
#include <stdio.h>
#include <stddef.h>
#include <sys/stat.h>
#include <sys/types.h>

__attribute__((weak)) FILE *fopen64(const char *path, const char *mode)
{
	return fopen(path, mode);
}

__attribute__((weak)) int fseeko64(FILE *stream, long long offset, int whence)
{
	return fseeko(stream, (off_t)offset, whence);
}

__attribute__((weak)) long long ftello64(FILE *stream)
{
	return (long long)ftello(stream);
}

__attribute__((weak)) int chdir(const char *path)
{
	(void)path;
	errno = ENOSYS;
	return -1;
}

struct passwd;
__attribute__((weak)) struct passwd *getpwnam(const char *name)
{
	(void)name;
	return NULL;
}

#if defined(CONFIG_PICOLIBC) || defined(CONFIG_NEWLIB_LIBC)
__attribute__((weak)) int lstat(const char *restrict path, struct stat *restrict buf)
{
	return stat(path, buf);
}
#endif
