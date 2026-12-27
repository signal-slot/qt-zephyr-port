/* Zephyr enters the application through `int main(void)`: the kernel's
 * bg_thread_main() calls main with no arguments.  A Qt application defines
 * `int main(int argc, char **argv)` and QCoreApplication reads (and
 * rewrites: it strips `-platform` and friends from argv) whatever x0/x1
 * happened to hold -- on the AM62P that was a pointer into .rodata and the
 * first write faulted.  The link wraps `main` (-Wl,--wrap=main in
 * zephyr/CMakeLists.txt) so the kernel's call lands here and the Qt main
 * gets a real argument vector. */

/* setenv() and strtok_r() are POSIX, not ISO C. Zephyr compiles C as -std=c17,
 * where glibc (native_sim) declares them only on request; newlib and
 * picolibc declare them anyway. */
#define _POSIX_C_SOURCE 200809L

#include <stdlib.h>
#include <string.h>

#ifdef CONFIG_ARCH_POSIX
#include <cmdline.h>          /* native_get_test_cmd_line_args() */
#include <posix_board_if.h>   /* posix_exit() */
#elif defined(CONFIG_QT_MAIN_SEMIHOSTING)
#include <stdio.h>
#include <zephyr/kernel.h>   /* first: the arch headers below need it */
#include <zephyr/arch/common/semihost.h>
#ifdef CONFIG_THREAD_ANALYZER
#include <zephyr/debug/thread_analyzer.h>
#endif
#endif

extern int __real_main(int argc, char **argv);

int __wrap_main(void)
{
	static char arg0[] = "zephyr";
	static char *argv[] = { arg0, 0 };

	/* PCRE2's JIT (QRegularExpression, hence the QML engine) writes machine
	 * code into heap memory and jumps to it.  On an MMU target Zephyr's
	 * heap is not executable, so that jump is an instruction abort; Qt
	 * honours this variable and falls back to the interpreter. */
	setenv("QT_ENABLE_REGEXP_JIT", "0", 0);
#ifdef CONFIG_QT_DEBUG_LOG
	/* No shell to set environment variables on the board: turn on the Qt
	 * Quick / RHI diagnostics the same way QSG_INFO=1 would. */
	setenv("QSG_INFO", "1", 1);
	setenv("QT_LOGGING_RULES", "qt.scenegraph.general=true;qt.rhi.general=true;qt.qpa.*=true;qt.quick3d.*=true", 1);   /* the last one is silent without Quick 3D */
	setenv("QZEPHYR_FRAME_LOG", "1", 1);   /* qzephyrwindow.cpp: a line per 60 frames + GL errors */
#endif
#ifdef CONFIG_QT_ENV
	/* CONFIG_QT_ENV="NAME=value;NAME2=value2": environment for the Qt
	 * application (there is no shell to set one).  Qt Quick / RHI knobs
	 * such as QSG_NO_DEPTH_BUFFER=1 or QSG_RENDER_LOOP=basic go here. */
	{
		static char env[sizeof(CONFIG_QT_ENV)];
		char *save = NULL;

		memcpy(env, CONFIG_QT_ENV, sizeof(env));
		for (char *kv = strtok_r(env, ";|", &save); kv; kv = strtok_r(NULL, ";|", &save)) {   /* '|' too: a ';' does not survive west's -DCONFIG_ path (CMake list) */
			char *eq = strchr(kv, '=');

			if (eq) {
				*eq = '\0';
				setenv(kv, eq + 1, 1);
			}
		}
	}
#endif
#ifdef CONFIG_ARCH_POSIX
	/* native_sim is a Linux program: give the Qt main the arguments that
	 * follow -testargs on its command line (QtTest takes test function
	 * names and options there), and end the program with what main
	 * returned, as ztest does on this board (TC_END_POST). Otherwise the
	 * simulator idles until -stop_at and always exits 0, and a script
	 * cannot tell a failed test from a passed one. */
	{
		int test_argc = 0;
		char **test_argv = NULL;
		static char *full_argv[64];
		int n = 0;

		native_get_test_cmd_line_args(&test_argc, &test_argv);
		full_argv[n++] = arg0;
		for (int i = 0; i < test_argc && n < (int)(sizeof(full_argv) / sizeof(full_argv[0])) - 1; i++) {
			full_argv[n++] = test_argv[i];
		}
		full_argv[n] = NULL;
		posix_exit(__real_main(n, full_argv));
	}
#elif defined(CONFIG_QT_MAIN_SEMIHOSTING)
	/* The same through semihosting, for QEMU (and a debugger): the
	 * arguments come from SYS_GET_CMDLINE (QEMU's -semihosting-config
	 * arg=...; its first word is the program, here replaced by arg0), and
	 * SYS_EXIT ends the program with main()'s value, which QEMU returns as
	 * its own exit status. Words are separated by spaces; there is no
	 * quoting. */
	{
		static char cmdline[1024];
		static char *full_argv[64];
		struct {
			char *buf;
			long len;
		} cmd = { cmdline, sizeof(cmdline) - 1 };
		struct {
			long reason;
			long code;
		} stop;
		char *save = NULL;
		int n = 0;
		int rc;

		full_argv[n++] = arg0;
		if (semihost_exec(SEMIHOST_GET_CMDLINE, &cmd) == 0) {
			cmdline[cmd.len < (long)sizeof(cmdline) ? cmd.len : (long)sizeof(cmdline) - 1] = '\0';
			/* Skip the first word, the program. */
			strtok_r(cmdline, " ", &save);
			for (char *w = strtok_r(NULL, " ", &save);
			     w && n < (int)(sizeof(full_argv) / sizeof(full_argv[0])) - 1;
			     w = strtok_r(NULL, " ", &save)) {
				full_argv[n++] = w;
			}
		}
		full_argv[n] = NULL;
		rc = __real_main(n, full_argv);
		fflush(stdout);
		fflush(stderr);
#ifdef CONFIG_THREAD_ANALYZER
		/* How much of each stack was used, for the threads still there. */
		thread_analyzer_print(0);
#endif
		stop.reason = 0x20026; /* ADP_Stopped_ApplicationExit */
		stop.code = rc;
		semihost_exec((enum semihost_instr)0x18, &stop); /* SYS_EXIT */
		return rc;
	}
#endif
	return __real_main(1, argv);
}
