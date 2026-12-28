# Qt's own autotests as Zephyr applications.
#
# A test of Qt's tree (qtbase/tests/auto/...) is declared with Qt's internal
# CMake API: qt_internal_add_test(), qt_internal_extend_target(), ... That
# API lives in Qt's build internals (Qt6BuildInternals). It makes host
# executables, CTest entries and install rules, and it needs the state of a
# Qt build. A Zephyr application is none of these: it is one library linked
# into Zephyr's `app` (see QtZephyrApp.cmake).
#
# So this file gives the same commands with the meaning a Zephyr firmware
# needs, and the test directory is used as it is:
#
# - qt_internal_add_test(<name> ...) makes the test a STATIC library, as
#   qt_add_executable() does in QtZephyrApp.cmake, when <name> is the test
#   this firmware is built for (QT_APP_TARGET). A directory often declares
#   several tests (tst_qstring, tst_qstring_restricted_ascii, ...); the
#   others become empty custom targets, so nothing else is compiled and
#   qt_internal_extend_target() or add_dependencies() on them still work.
# - Test data (TESTDATA) is always built in as resources, as Qt does for
#   Android, iOS, WebAssembly and INTEGRITY: Zephyr has no file system with
#   the test's source directory on it.
# - Helper programs (qt_internal_add_executable, qt_internal_add_test_helper)
#   are started by tests through QProcess. Zephyr has no processes, so they
#   are empty custom targets too; the test functions that need them fail or
#   skip, and that is a result of the run, not hidden here.
#
# Only what Qt's tests use is covered. A command or option that is not
# handled stops configure with a message instead of being ignored.
#
# Before the test directory is processed, QT_BUILD_STANDALONE_TESTS is set:
# every test's CMakeLists.txt starts with
#   if(NOT QT_BUILD_STANDALONE_TESTS AND NOT QT_BUILDING_QT)
#       find_package(Qt6BuildInternals ...)
# and that package is what this file replaces.

include_guard(GLOBAL)

# The defines Qt's build gives every test (qtbase/cmake/QtInternalTargets.cmake,
# the qt_internal_add_global_definition() calls without SCOPE).
# qt_internal_add_test() itself drops QT_NO_NARROWING_CONVERSIONS_IN_CONNECT.
set(_QT_ZEPHYR_TEST_GLOBAL_DEFINES
    QT_NO_JAVA_STYLE_ITERATORS
    QT_NO_QASCONST
    QT_NO_QEXCHANGE
    QT_NO_QSNPRINTF
    QT_EXPLICIT_QFILE_CONSTRUCTION_FROM_PATH
    QT_NO_FOREACH
)

# The keywords of qt_internal_add_test() (qtbase/cmake/QtTestHelpers.cmake,
# qt_internal_get_test_arg_definitions, and the default target arguments of
# QtTargetHelpers.cmake).
set(_QT_ZEPHYR_TEST_OPTIONS
    RUN_SERIAL EXCEPTIONS NO_EXCEPTIONS GUI QMLTEST CATCH LOWDPI NO_WRAPPER
    BUILTIN_TESTDATA MANUAL NO_BATCH NO_INSTALL BUNDLE_ANDROID_OPENSSL_LIBS
    NO_WASM_DEFAULT_FILES)
set(_QT_ZEPHYR_TEST_SINGLE OUTPUT_DIRECTORY WORKING_DIRECTORY TIMEOUT VERSION)
set(_QT_ZEPHYR_TARGET_MULTI
    SOURCES LIBRARIES INCLUDE_DIRECTORIES SYSTEM_INCLUDE_DIRECTORIES DEFINES
    COMPILE_OPTIONS LINK_OPTIONS MOC_OPTIONS DISABLE_AUTOGEN_TOOLS
    ENABLE_AUTOGEN_TOOLS NO_PCH_SOURCES NO_UNITY_BUILD_SOURCES
    PUBLIC_LIBRARIES PUBLIC_INCLUDE_DIRECTORIES PUBLIC_DEFINES
    PUBLIC_COMPILE_OPTIONS PUBLIC_LINK_OPTIONS
    DBUS_ADAPTOR_BASENAME DBUS_ADAPTOR_FLAGS DBUS_ADAPTOR_SOURCES
    DBUS_INTERFACE_BASENAME DBUS_INTERFACE_FLAGS DBUS_INTERFACE_SOURCES
    PLUGIN_TYPES)
set(_QT_ZEPHYR_TEST_MULTI
    QML_IMPORTPATH TESTDATA QT_TEST_SERVER_LIST
    ANDROID_TESTRUNNER_PRE_TEST_ADB_COMMANDS TEST_PROPERTIES
    ${_QT_ZEPHYR_TARGET_MULTI})

# find_package() the Qt modules a test names (Qt::CorePrivate, Qt::Gui, ...),
# as Qt6BuildInternals does for a standalone test. Since Qt 6.9 a private
# module is a package of its own (Qt6CorePrivate).
function(_qt_zephyr_test_find_modules)
    set(_modules "")
    foreach(_lib IN LISTS ARGN)
        if(_lib MATCHES "^Qt6?::([A-Za-z0-9_]+)$")
            list(APPEND _modules "${CMAKE_MATCH_1}")
        endif()
    endforeach()
    # Before Qt 6.9 a private module (CorePrivate) is a target of its public
    # module's package: there is no Qt6CorePrivate to find, and asking for it
    # fails. Name the public module then.
    set(_found_modules "")
    foreach(_module IN LISTS _modules)
        if(_module MATCHES "^(.+)Private$"
           AND NOT EXISTS "$ENV{QT_ZEPHYR_PREFIX}/lib/cmake/Qt6${_module}")
            list(APPEND _found_modules "${CMAKE_MATCH_1}")
        else()
            list(APPEND _found_modules "${_module}")
        endif()
    endforeach()
    set(_modules ${_found_modules})
    if(_modules)
        list(REMOVE_DUPLICATES _modules)
        # Global: the test's library is linked into `app`, in another
        # directory, which must see the targets too.
        set(CMAKE_FIND_PACKAGE_TARGETS_GLOBAL ON)
        find_package(Qt6 REQUIRED COMPONENTS ${_modules})
    endif()
endfunction()

# Whether <target> is the test this firmware is built for, a real target.
function(_qt_zephyr_test_is_built _out _target)
    set(_built FALSE)
    if(TARGET "${_target}")
        get_target_property(_type "${_target}" TYPE)
        if(_type STREQUAL "STATIC_LIBRARY")
            set(_built TRUE)
        endif()
    endif()
    set(${_out} ${_built} PARENT_SCOPE)
endfunction()

# Apply the target arguments (SOURCES, LIBRARIES, DEFINES, ...) of a parsed
# call with prefix <prefix> to <target>.
macro(_qt_zephyr_test_apply _target _prefix)
    foreach(_unsupported IN ITEMS LINK_OPTIONS PUBLIC_LINK_OPTIONS
            DBUS_ADAPTOR_SOURCES DBUS_INTERFACE_SOURCES PLUGIN_TYPES)
        if(${_prefix}_${_unsupported})
            message(FATAL_ERROR "QtZephyrTest: ${_unsupported} of ${_target} is not supported")
        endif()
    endforeach()
    if(${_prefix}_SOURCES)
        target_sources(${_target} PRIVATE ${${_prefix}_SOURCES})
    endif()
    _qt_zephyr_test_find_modules(${${_prefix}_LIBRARIES} ${${_prefix}_PUBLIC_LIBRARIES})
    target_link_libraries(${_target} PRIVATE ${${_prefix}_LIBRARIES}
        PUBLIC ${${_prefix}_PUBLIC_LIBRARIES})
    target_include_directories(${_target} PRIVATE ${${_prefix}_INCLUDE_DIRECTORIES}
        PUBLIC ${${_prefix}_PUBLIC_INCLUDE_DIRECTORIES})
    if(${_prefix}_SYSTEM_INCLUDE_DIRECTORIES)
        target_include_directories(${_target} SYSTEM PRIVATE ${${_prefix}_SYSTEM_INCLUDE_DIRECTORIES})
    endif()
    target_compile_definitions(${_target} PRIVATE ${${_prefix}_DEFINES}
        PUBLIC ${${_prefix}_PUBLIC_DEFINES})
    target_compile_options(${_target} PRIVATE ${${_prefix}_COMPILE_OPTIONS}
        PUBLIC ${${_prefix}_PUBLIC_COMPILE_OPTIONS})
    if(${_prefix}_MOC_OPTIONS)
        set_property(TARGET ${_target} APPEND PROPERTY AUTOMOC_MOC_OPTIONS ${${_prefix}_MOC_OPTIONS})
    endif()
endmacro()

function(qt_internal_add_test _name)
    cmake_parse_arguments(PARSE_ARGV 1 arg
        "${_QT_ZEPHYR_TEST_OPTIONS}" "${_QT_ZEPHYR_TEST_SINGLE}" "${_QT_ZEPHYR_TEST_MULTI}")
    if(arg_UNPARSED_ARGUMENTS)
        message(FATAL_ERROR "QtZephyrTest: unknown arguments of ${_name}: ${arg_UNPARSED_ARGUMENTS}")
    endif()
    if(NOT _name STREQUAL QT_ZEPHYR_TEST_TARGET)
        add_custom_target(${_name})
        return()
    endif()
    if(arg_QMLTEST OR arg_CATCH)
        message(FATAL_ERROR "QtZephyrTest: QMLTEST and CATCH tests (${_name}) are not supported")
    endif()

    _qt_zephyr_test_find_modules(Qt6::Core Qt6::Test)
    # The STATIC library of QtZephyrApp.cmake's qt_add_executable().
    qt_add_executable(${_name} ${arg_SOURCES})
    set(arg_SOURCES "")
    # Qt's tests include their moc output ("tst_foo.moc"); Qt's internal
    # API turns moc on per target (qt_autogen_tools_initial_setup).
    set_target_properties(${_name} PROPERTIES AUTOMOC ON)
    target_include_directories(${_name} PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}" "${CMAKE_CURRENT_BINARY_DIR}")
    target_compile_definitions(${_name} PRIVATE ${_QT_ZEPHYR_TEST_GLOBAL_DEFINES})
    _qt_zephyr_test_apply(${_name} arg)
    target_link_libraries(${_name} PRIVATE Qt6::Core Qt6::Test)

    # Built-in test data, as qt_internal_add_test() makes it when
    # builtin_testdata is set: the files and the directory's BLACKLIST under
    # ":/", and BUILTIN_TESTDATA defined (QFINDTESTDATA looks there).
    target_compile_definitions(${_name} PRIVATE BUILTIN_TESTDATA)
    set(_files ${arg_TESTDATA})
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/BLACKLIST")
        list(APPEND _files BLACKLIST)
    endif()
    # A TESTDATA entry may be a directory ("stream/qt4.9/"): its files.
    set(_expanded "")
    foreach(_f IN LISTS _files)
        if(IS_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/${_f}")
            file(GLOB_RECURSE _in RELATIVE "${CMAKE_CURRENT_SOURCE_DIR}"
                "${CMAKE_CURRENT_SOURCE_DIR}/${_f}/*")
            list(APPEND _expanded ${_in})
        else()
            list(APPEND _expanded "${_f}")
        endif()
    endforeach()
    if(_expanded)
        list(REMOVE_DUPLICATES _expanded)
        qt_add_resources(${_name} "${_name}_testdata_builtin"
            PREFIX "/" BASE "${CMAKE_CURRENT_SOURCE_DIR}" FILES ${_expanded})
    endif()
    message(STATUS "QtZephyrTest: ${_name} is the test of this firmware")
endfunction()

function(qt_internal_extend_target _target)
    cmake_parse_arguments(PARSE_ARGV 1 arg
        "" "" "CONDITION;CONDITION_INDEPENDENT_SOURCES;${_QT_ZEPHYR_TARGET_MULTI}")
    if(arg_UNPARSED_ARGUMENTS)
        message(FATAL_ERROR "QtZephyrTest: unknown arguments for ${_target}: ${arg_UNPARSED_ARGUMENTS}")
    endif()
    _qt_zephyr_test_is_built(_built ${_target})
    if(NOT _built)
        return()
    endif()
    if(arg_CONDITION_INDEPENDENT_SOURCES)
        target_sources(${_target} PRIVATE ${arg_CONDITION_INDEPENDENT_SOURCES})
    endif()
    # Qt evaluates the condition with qt_evaluate_config_expression(), which
    # takes the syntax of if(). The QT_FEATURE_* variables are set by
    # find_package() of the modules (qt_make_features_available()).
    if("x${arg_CONDITION}" STREQUAL "x")
        set(arg_CONDITION ON)
    endif()
    if(${arg_CONDITION})
        _qt_zephyr_test_apply(${_target} arg)
    endif()
endfunction()

function(qt_internal_undefine_global_definition _target)
    _qt_zephyr_test_is_built(_built ${_target})
    if(NOT _built)
        return()
    endif()
    get_target_property(_defs ${_target} COMPILE_DEFINITIONS)
    if(_defs)
        list(REMOVE_ITEM _defs ${ARGN})
        set_property(TARGET ${_target} PROPERTY COMPILE_DEFINITIONS "${_defs}")
    endif()
endfunction()

function(qt_internal_add_resource _target)
    _qt_zephyr_test_is_built(_built ${_target})
    if(_built)
        qt_add_resources(${_target} ${ARGN})
    endif()
endfunction()

# Helper programs: started through QProcess, which Zephyr does not have.
function(qt_internal_add_executable _name)
    add_custom_target(${_name})
endfunction()

function(qt_internal_add_test_helper _name)
    add_custom_target(${_name})
endfunction()

function(qt_autogen_tools_initial_setup _target)
endfunction()

function(qt_internal_add_harmonyos_test_rawfiles)
endfunction()

function(qt_internal_is_in_test_batch _out)
    set(${_out} FALSE PARENT_SCOPE)
endfunction()
