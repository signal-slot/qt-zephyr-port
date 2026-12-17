#!/usr/bin/env python3
"""Resolve the known conflicts of the Zephyr port when it is replayed onto a
newer upstream. Every rule matches a conflict block exactly; an unknown block
is left alone and the script exits 1, so nothing is guessed."""
import re, subprocess, sys
Z = 'CMAKE_SYSTEM_NAME STREQUAL "Zephyr"'
def rule(path, ours, theirs):
    o = ours.strip('\n'); t = theirs
    if path.endswith('qtestsupport_core.cpp') and o == '' and 'is_always_lock_free' in t:
        return ours            # upstream 2983318421 removed the assert the port had to guard
    if path.endswith('qrhigles2.cpp') and o == '' and 'The shader object is not cached' in t:
        return ours            # upstream bc322fc237 has the glDeleteShader itself
    # qtquick3d dev: upstream 8874f619 replaced tinyexr by its own EXR reader (which
    # already honours QT_CONFIG(thread)), and the IBL baker now calls
    # QSSGBufferManager::createEnvironmentMap, so only the sample count is carried.
    if path.endswith('qssgrenderloadedtexture.cpp') and 'qssgexrreader_p.h' in o and 'TINYEXR_USE_THREAD' in t:
        return ours
    if path.endswith('qssgiblbaker.cpp') and 'createEnvironmentMap' in o and 'QRhiTexture *envCubeMap' in t:
        return ours
    if path.endswith('qssgrenderbuffermanager.cpp') and o == '    const int maxSampleCount = 1024;' and 'QT_QUICK3D_IBL_SAMPLES' in t:
        return t.replace('sampleCount x', 'maxSampleCount x').replace('static const int sampleCount =', 'static const int maxSampleCount =')
    # qlockfile_unix.cpp: the port uses its at-file functions under QT_LOCKFILE_AT_FILE_FUNCTIONS
    # (AT_FDCWD and not Zephyr). Upstream a2d14d8b338 wrote the fstatat() check with POSIX names
    # instead of QT_STATBUF/QT_FSTATAT; the port's line is upstream's, with that macro.
    if path.endswith('qlockfile_unix.cpp') and 'QT_LOCKFILE_AT_FILE_FUNCTIONS' not in o \
            and t.count('defined(QT_LOCKFILE_AT_FILE_FUNCTIONS)') == 1 and o.count('defined(AT_FDCWD)') == 1 \
            and 'fstatat' in o.lower() and 'fstatat' in t.lower():
        return ours.replace('defined(AT_FDCWD)', 'defined(QT_LOCKFILE_AT_FILE_FUNCTIONS)')
    # 6.8: upstream f1ee14ddea (VxWorks time zones, in v6.8.6) excludes VxWorks on the line where
    # the port excludes Zephyr. Both are kept, in the order 6.12 and dev have them.
    if path.endswith('qtimezone.cpp') and t.strip() == '#elif defined(Q_OS_UNIX) && !defined(Q_OS_ZEPHYR)' \
            and o.startswith('#elif defined(Q_OS_UNIX) && ') and '\n' not in o and 'ZEPHYR' not in o:
        return o + ' && !defined(Q_OS_ZEPHYR)\n'
    # 6.8: upstream put a qml_debug block just above the UNIX sources; upstream's lines are kept and
    # the port's condition goes on its last line.
    if path.endswith('src/qml/CMakeLists.txt') and t.strip() == 'qt_internal_extend_target(Qml CONDITION UNIX OR ' + Z \
            and o.endswith('\nqt_internal_extend_target(Qml CONDITION UNIX') and Z not in o:
        return o + ' OR ' + Z + '\n'
    if path.endswith('corelib/CMakeLists.txt'):
        if 'qlocale' not in t and 'OR ' + Z in t and 'NOT WASM' in t:
            if o == 'qt_internal_extend_target(Core CONDITION UNIX AND NOT APPLE AND NOT WASM AND NOT ANDROID':
                return 'qt_internal_extend_target(Core\n    CONDITION (UNIX AND NOT APPLE AND NOT WASM AND NOT ANDROID) OR ' + Z + '\n'
            if o == 'qt_internal_extend_target(Core\n    CONDITION\n        UNIX AND NOT (APPLE OR WASM OR ANDROID)' or o == '    CONDITION\n        UNIX AND NOT (APPLE OR WASM OR ANDROID)':
                return ours.rstrip('\n').replace('UNIX AND NOT (APPLE OR WASM OR ANDROID)', '(UNIX AND NOT (APPLE OR WASM OR ANDROID)) OR ' + Z) + '\n'
        # qcollator_posix.cpp: upstream writes the exclusions as one list (and adds to it on dev).
        # The port commit has the form of v6.12.1 or, since upstream's 6.12 changed it, the list form.
        m = re.search(r'UNIX AND NOT \((QT_FEATURE_icu OR [A-Z ]+)\)$', o)
        if ('NOT MACOS AND NOT QT_FEATURE_icu' in t or '(UNIX OR ' + Z + ') AND NOT (QT_FEATURE_icu OR' in t) and m:
            return ours.rstrip('\n')[:m.start()] + '(UNIX OR ' + Z + ') AND NOT (' + m.group(1) + ')\n'
        # Back onto a release from before upstream's 6.12 wrote these two conditions as lists
        # (v6.12.1 and older): the one-line forms those releases' port commits have.
        if o == 'qt_internal_extend_target(Core CONDITION UNIX AND NOT APPLE AND NOT WASM AND NOT ANDROID' \
                and '(UNIX AND NOT (APPLE OR WASM OR ANDROID)) OR ' + Z in t:
            return 'qt_internal_extend_target(Core\n    CONDITION (UNIX AND NOT APPLE AND NOT WASM AND NOT ANDROID) OR ' + Z + '\n'
        if o == 'qt_internal_extend_target(Core CONDITION UNIX AND NOT MACOS AND NOT QT_FEATURE_icu' \
                and '(UNIX OR ' + Z + ') AND NOT (QT_FEATURE_icu OR MACOS)' in t:
            return 'qt_internal_extend_target(Core CONDITION (UNIX OR ' + Z + ') AND NOT MACOS AND NOT QT_FEATURE_icu\n'
        if 'qhitrace' in o and 'qeventdispatcher_zephyr.cpp' in t and 'qzephyr_libc_stubs.cpp' in t:
            return ours + ')\n\n' + theirs   # both blocks; the common ")" after the conflict closes the second
    return None
pat = re.compile(r'<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n', re.S)
bad = 0
for path in subprocess.run(['git', 'diff', '--name-only', '--diff-filter=U'], capture_output=True, text=True).stdout.split():
    s = open(path).read()
    def sub(m):
        global bad
        r = rule(path, m.group(1), m.group(2))
        if r is None:
            bad += 1; print('UNKNOWN conflict in', path, file=sys.stderr); return m.group(0)
        return r
    s2 = pat.sub(sub, s)
    open(path, 'w').write(s2)
    if '<<<<<<<' not in s2:
        subprocess.run(['git', 'add', path], check=True)
sys.exit(1 if bad else 0)
