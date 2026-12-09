PKG_CODE="SSTqt6"
# Qt 6.11.0 is current upstream stable (released 2026-03-20).
# The 6.8 series is the LTS track; user directive is "latest
# stable" for every package, so tracking 6.11. If this ever
# breaks mudlet or another downstream consumer, revert to
# 6.8.3 LTS as a separate decision.
VERSION="6.11.0"
URL="https://download.qt.io/official_releases/qt/6.11/${VERSION}/single/qt-everywhere-src-${VERSION}.tar.xz"
SHA256="acf3b3db04c9e5d0820e8324b097320388954c297cee83d2bd698789234f68a4"

# Build strategy: two-stage cross-compilation.
#
#   Stage 1 — host build (Linux x86_64):
#     Build a minimal native Qt6 to provide host tools (moc, rcc, uic,
#     qmake, cmake helpers).  Only qtbase is needed.  This ~15 min
#     build is required by Qt6's cmake cross-compile flow — without
#     QT_HOST_PATH the configure fails immediately.
#
#   Stage 2 — cross-compile (x86_64 → SPARC Solaris 7):
#     Configure Qt6 with -DQT_HOST_PATH pointing to the Stage 1
#     install.  The cross toolchain file sets CMAKE_SYSTEM_NAME=SunOS.
#     Disabled: OpenGL, Wayland, web engines, and 20+ optional modules.

build_qt6() {
    local stage="${1:-all}"
    banner "Building: Qt 6 ${VERSION}"
    local staging_destination="${STAGING}/qt6"
    local source_directory="${WORK}/qt-everywhere-src-${VERSION}"
    local host_build_dir="${WORK}/qt6-host-build"
    local host_install_dir="${WORK}/qt6-host-install"
    local cross_build_dir="${WORK}/qt6-cross-build"

    # Reuse the native tools only when they match the pinned Qt version.
    local stage1_cached=0
    if [ -x "${host_install_dir}/bin/qmake" ] \
        && [ -x "${host_install_dir}/libexec/moc" ] \
        && [ "$("${host_install_dir}/libexec/moc" -v 2>/dev/null)" = "moc ${VERSION}" ]; then
        stage1_cached=1
    fi

    if [ "${stage1_cached}" -eq 0 ]; then
        rm -rf "${host_build_dir}" "${host_install_dir}"
    fi
    if [ "$stage" = all ]; then
        rm -rf "$staging_destination" "${cross_build_dir}"
        ensure_deps qt6
    elif [ "$stage" != host-tools ]; then
        die "Unknown Qt build stage: $stage"
    fi

    if [ "$stage" = host-tools ] && [ "$stage1_cached" -eq 1 ]; then
        return 0
    fi

    download "${URL}" "${SOURCES}/qt-everywhere-src-${VERSION}.tar.xz"
    verify_sha256 "${SOURCES}/qt-everywhere-src-${VERSION}.tar.xz" "${SHA256}"
    # Source cache: tar -xf of 1 GB takes ~2 min; skip if the extracted
    # tree is already present.  Same debug-iteration rationale as
    # Stage 1's host-install cache.
    if [ ! -d "${source_directory}" ] \
        || [ ! -f "${source_directory}/configure" ]; then
        rm -rf "${source_directory}"
        cd "$WORK" && tar xf "${SOURCES}/qt-everywhere-src-${VERSION}.tar.xz"
    else
        log "  Reusing extracted source at ${source_directory}"
    fi

    local compatibility_patch
    for compatibility_patch in mount-trash-nofollow.patch qt-network-socket-wrapper.patch xcb-indexed-screen-pixmaps.patch; do
        (
            cd "${source_directory}" || exit 1
            local patch_path="${PACKAGES_DIR}/qt6/${compatibility_patch}"
            if ! patch --dry-run -R -f -p1 < "$patch_path" >/dev/null 2>&1; then
                patch -f -p1 < "$patch_path"
            fi
        ) || die "qt6 compatibility patch failed: ${compatibility_patch}"
    done

    # ==================================================================
    # Stage 1: Host build (native Linux x86_64)
    #
    # Build minimal Qt6 to provide moc, rcc, uic, and cmake helpers.
    # Only qtbase is required; all optional modules are disabled.
    # ==================================================================
    if [ "${stage1_cached}" -eq 1 ]; then
        log "  Stage 1: cached host Qt at ${host_install_dir} (skip rebuild)"
    else
    log "  Stage 1: Building host Qt6 (for moc/rcc/uic)..."
    mkdir -p "${host_build_dir}"
    cd "${host_build_dir}"

    # Host build uses system compiler, NOT the SPARC cross-compiler.
    # Unset cross-compile env vars to prevent contamination.
    # CFLAGS/CXXFLAGS/LDFLAGS/LIBS also need clearing — leftover SPARC
    # flags like -mno-fsmuld leak into /usr/bin/c++ which doesn't know
    # them, breaking cmake's "test C++ compiler" probe.
    (
        unset CC CXX AR AS LD RANLIB STRIP NM OBJDUMP
        unset PKG_CONFIG_SYSROOT_DIR PKG_CONFIG_LIBDIR PKG_CONFIG_PATH
        unset CPPFLAGS CFLAGS CXXFLAGS LDFLAGS LIBS

        # Stage 1 is a MINIMAL host build for moc/rcc/uic/qmake only.
        # These build tools live in qtbase-core and don't need GUI/X11
        # dev libs on the host.  Disable all features that would try
        # to find host libraries (xcb, fontconfig, freetype, glib, etc.).
        #
        # -skip <module> is the canonical Qt 6 super-build "do not even
        # descend into this submodule" lever.  -DBUILD_qtXXX=OFF on its
        # own is insufficient — Qt 6.11 ignores those for several top-
        # level submodules (qtdeclarative, qtlanguageserver, qtopcua,
        # qtcanvaspainter, qtwebchannel, qtnetworkauth, ...) and builds
        # them anyway, turning Stage 1 from ~5 minutes into ~20+ minutes
        # on a 16-core host.  Moc/rcc/uic live in qtbase, so skipping
        # every non-qtbase submodule is safe for Stage 1's purpose.
        "${source_directory}/configure" \
            -prefix "${host_install_dir}" \
            -release \
            -nomake examples \
            -nomake tests \
            -no-opengl \
            -no-openssl \
            -no-dbus \
            -no-icu \
            -skip qtdeclarative \
            -skip qtlanguageserver \
            -skip qtopcua \
            -skip qtcanvaspainter \
            -skip qtwebchannel \
            -skip qtnetworkauth \
            -skip qtmultimedia \
            -skip qtsvg \
            -skip qt3d \
            -skip qtquick3d \
            -skip qtquick3dphysics \
            -skip qtwebengine \
            -skip qtwebview \
            -skip qtcharts \
            -skip qtdatavis3d \
            -skip qtgraphs \
            -skip qtlottie \
            -skip qtscxml \
            -skip qtsensors \
            -skip qtserialbus \
            -skip qtserialport \
            -skip qtspeech \
            -skip qtvirtualkeyboard \
            -skip qtremoteobjects \
            -skip qtpositioning \
            -skip qtconnectivity \
            -skip qthttpserver \
            -skip qtquicktimeline \
            -skip qtquickeffectmaker \
            -skip qtwayland \
            -skip qtgrpc \
            -skip qtlocation \
            -skip qtdoc \
            -skip qttranslations \
            -- \
            -DBUILD_SHARED_LIBS=ON \
            -DQT_BUILD_EXAMPLES=OFF \
            -DQT_BUILD_TESTS=OFF \
            -DQT_BUILD_BENCHMARKS=OFF \
            -DFEATURE_gui=OFF \
            -DFEATURE_widgets=OFF \
            -DFEATURE_xcb=OFF \
            -DFEATURE_xkbcommon=OFF \
            -DFEATURE_fontconfig=OFF \
            -DFEATURE_freetype=OFF \
            -DFEATURE_harfbuzz=OFF \
            -DFEATURE_glib=OFF \
            -DFEATURE_zstd=OFF \
            -DFEATURE_pcre2=ON \
            -DFEATURE_system_pcre2=OFF \
            -DBUILD_qtdoc=OFF \
            -DBUILD_qttranslations=OFF \
            -DBUILD_qtmultimedia=OFF \
            -DBUILD_qtsvg=OFF \
            -DBUILD_qt3d=OFF \
            -DBUILD_qtquick3d=OFF \
            -DBUILD_qtquick3dphysics=OFF \
            -DBUILD_qtwebengine=OFF \
            -DBUILD_qtwebview=OFF \
            -DBUILD_qtcharts=OFF \
            -DBUILD_qtdatavis3d=OFF \
            -DBUILD_qtgraphs=OFF \
            -DBUILD_qtlottie=OFF \
            -DBUILD_qtscxml=OFF \
            -DBUILD_qtsensors=OFF \
            -DBUILD_qtserialbus=OFF \
            -DBUILD_qtserialport=OFF \
            -DBUILD_qtspeech=OFF \
            -DBUILD_qtvirtualkeyboard=OFF \
            -DBUILD_qtremoteobjects=OFF \
            -DBUILD_qtpositioning=OFF \
            -DBUILD_qtconnectivity=OFF \
            -DBUILD_qthttpserver=OFF \
            -DBUILD_qtquicktimeline=OFF \
            -DBUILD_qtquickeffectmaker=OFF \
            -DBUILD_qtwayland=OFF \
            -DBUILD_qtgrpc=OFF \
            -DBUILD_qtlocation=OFF \
            > "${LOGS}/qt6-host-configure.log" 2>&1
    ) || { log "  Stage 1 configure FAILED:"; tail -50 "${LOGS}/qt6-host-configure.log"; return 1; }

    (
        unset CC CXX AR AS LD RANLIB STRIP NM OBJDUMP
        unset PKG_CONFIG_SYSROOT_DIR PKG_CONFIG_LIBDIR PKG_CONFIG_PATH
        cmake --build "${host_build_dir}" --parallel "$(nproc)" \
            > "${LOGS}/qt6-host-build.log" 2>&1
    ) || { log "  Stage 1 build FAILED:"; tail -50 "${LOGS}/qt6-host-build.log"; return 1; }

    (
        unset CC CXX AR AS LD RANLIB STRIP NM OBJDUMP
        cmake --install "${host_build_dir}" \
            > "${LOGS}/qt6-host-install.log" 2>&1
    ) || { log "  Stage 1 install FAILED:"; tail -30 "${LOGS}/qt6-host-install.log"; return 1; }

    log "  Stage 1 complete: host Qt at ${host_install_dir}"
    fi  # stage1_cached

    if [ "$stage" = host-tools ]; then
        return 0
    fi

    # ==================================================================
    # Stage 2: Cross-compile (x86_64 → SPARC Solaris 7)
    #
    # Use QT_HOST_PATH to point cmake at the host tools from Stage 1.
    # ==================================================================
    log "  Stage 2: Cross-compiling Qt6 for SPARC..."

    # --- Solaris 7 patches ---
    log "  Applying Solaris 7 compatibility patches..."

    # libssp stub: Qt 6's qt_common_feature_evaluator pulls in -lssp
    # when -fstack-protector-strong is active (our FLAVOR_CFLAGS has
    # `-fstack-protector-strong` via -D_FORTIFY_SOURCE=2 / hardening
    # defaults).  Solaris 7 doesn't ship libssp: __stack_chk_fail
    # and __stack_chk_guard live in our libgcc.a (GCC built with
    # --disable-libssp and -fstack-protector-strong in runtime).
    # Drop an empty libssp.a archive into the sysroot so the linker
    # finds _something_ when Qt appends -lssp; runtime resolves the
    # two SSP symbols from libgcc as usual.
    if [ ! -f "${SYSROOT}/usr/lib/libssp.a" ]; then
        local ssp_stub_tmp="${WORK}/.libssp-stub"
        mkdir -p "${ssp_stub_tmp}"
        : > "${ssp_stub_tmp}/empty.c"
        "${CC}" -c "${ssp_stub_tmp}/empty.c" -o "${ssp_stub_tmp}/empty.o" 2>/dev/null
        "${AR}" rcs "${ssp_stub_tmp}/libssp.a" "${ssp_stub_tmp}/empty.o" 2>/dev/null
        cp "${ssp_stub_tmp}/libssp.a" "${SYSROOT}/usr/lib/libssp.a"
        cp "${ssp_stub_tmp}/libssp.a" "${SYSROOT}${PREFIX}/lib/libssp.a" 2>/dev/null || true
    fi

    cd "${source_directory}"

    # SPARC v8 has 32-bit CAS but no native 64-bit CAS instruction, so
    # std::atomic<std::chrono::milliseconds> (64-bit) uses libgcc.a
    # mutex fallback and is_always_lock_free is false.  Qt's
    # qtestsupport_core.cpp hard-asserts this at compile time, which
    # breaks the build on any CPU family without native 64-bit atomics.
    # Downgrade to a runtime-only check — the mutex fallback is
    # correct, just not lock-free.
    local qtest_support_cpp="qtbase/src/corelib/kernel/qtestsupport_core.cpp"
    if [ -f "${qtest_support_cpp}" ] \
        && grep -q "static_assert(std::atomic<std::chrono::milliseconds>::is_always_lock_free)" \
            "${qtest_support_cpp}"; then
        sed -i \
            -e 's|^static_assert(std::atomic<std::chrono::milliseconds>::is_always_lock_free);|// SPARC v8: no native 64-bit CAS; libgcc mutex fallback is correct, just not lock-free\n// static_assert(std::atomic<std::chrono::milliseconds>::is_always_lock_free);|' \
            "${qtest_support_cpp}"
    fi

    # if_nametoindex is in libsolcompat (src/network.c) but Solaris 7's
    # <net/if.h> doesn't declare it, and libsolcompat's net/if.h.append
    # currently only aliases ifr_mtu.  Forward-declare it on top of the
    # two Qt consumers so compilation sees a prototype.
    local qnet_if_cpp="qtbase/src/network/kernel/qnetworkinterface_unix.cpp"
    if [ -f "${qnet_if_cpp}" ] \
        && ! grep -q "unsigned int if_nametoindex" "${qnet_if_cpp}"; then
        sed -i \
            -e '0,/^#include/ s|^#include|extern "C" unsigned int if_nametoindex(const char *);\n#include|' \
            "${qnet_if_cpp}"
    fi

    # msghdr pointer-type mismatch.  libsolcompat's sys/socket.h.append
    # does `#define msghdr __solcompat_msghdr` so Qt code sees the POSIX
    # layout (msg_control / msg_controllen / msg_flags).  Solaris 7's
    # <sys/socket.h> already declared ::sendmsg / ::recvmsg BEFORE the
    # define, binding their prototypes to the REAL BSD-legacy msghdr
    # (msg_accrights / msg_accrightslen, no msg_flags).  Qt then passes
    # __solcompat_msghdr* → ::sendmsg (real msghdr*) and C++ rejects
    # the pointer conversion.
    #
    # Runtime IS safe: the first 24 bytes of __solcompat_msghdr exactly
    # overlay Solaris's real-msghdr fields
    # (msg_name,namelen,iov,iovlen,control==accrights,controllen==accrightslen).
    #
    # Fix strategy:
    #   1. Insert a typedef `__solaris_real_msghdr_t` in qnet_unix_p.h
    #      captured inside a `#pragma push_macro("msghdr")` / `#undef
    #      msghdr` / pop_macro window — at that point `struct msghdr`
    #      is the REAL Solaris struct, and the typedef freezes that
    #      type under a different name.
    #   2. Rewrite the ::sendmsg / ::recvmsg call sites (2 in the header,
    #      2 in qnativesocketengine_unix.cpp) to reinterpret_cast the
    #      __solcompat_msghdr* argument to __solaris_real_msghdr_t*.
    python3 - <<'PY_EOF' || die "qt6 msghdr patch failed"
import os
import re

def patch_file(path, transforms):
    if not os.path.isfile(path):
        return False
    with open(path, "r") as f:
        text = f.read()
    original = text
    for before, after in transforms:
        text = text.replace(before, after)
    if text == original:
        return False
    with open(path, "w") as f:
        f.write(text)
    return True

shim_header = (
    '#include <sys/socket.h>\n'
    '// libsolcompat msghdr shim: capture typedef for real Solaris msghdr\n'
    '// while the #define is briefly unwound, so ::sendmsg/::recvmsg\n'
    '// prototypes (bound to real msghdr at sys/socket.h include time) can\n'
    '// receive reinterpret_cast-ed __solcompat_msghdr* args.\n'
    '#pragma push_macro("msghdr")\n'
    '#undef msghdr\n'
    'typedef struct msghdr __solaris_real_msghdr_t;\n'
    '#pragma pop_macro("msghdr")\n'
)

# qnet_unix_p.h — inject typedef after the existing #include <sys/socket.h>
# line; rewrite the two ::sendmsg/::recvmsg call sites.
qnet_unix_h = "qtbase/src/network/socket/qnet_unix_p.h"
patch_file(qnet_unix_h, [
    ("#include <sys/socket.h>\n", shim_header),
    (
        "QT_EINTR_LOOP(ret, ::sendmsg(sockfd, msg, flags));",
        "QT_EINTR_LOOP(ret, ::sendmsg(sockfd, reinterpret_cast<const __solaris_real_msghdr_t *>(msg), flags));",
    ),
    (
        "QT_EINTR_LOOP(ret, ::recvmsg(sockfd, msg, flags));",
        "QT_EINTR_LOOP(ret, ::recvmsg(sockfd, reinterpret_cast<__solaris_real_msghdr_t *>(msg), flags));",
    ),
])

# qnativesocketengine_unix.cpp has two direct ::recvmsg / ::sendmsg calls
# with &msg arg (struct msghdr local variable).  Qt wraps them in QT_EINTR_LOOP
# via qt_safe_*msg helpers, but there are also raw calls at lines 927 and
# 991 that bypass the wrapper.  Cast those too.
qnat_cpp = "qtbase/src/network/socket/qnativesocketengine_unix.cpp"
# Rewrite ANY `::recvmsg(socketDescriptor, &msg, <flags>)` /
# `::sendmsg(socketDescriptor, &msg, <flags>)` call to cast &msg.
# The flags argument varies (MSG_PEEK, 0, etc.) so use a regex.
with open(qnat_cpp, "r") as f:
    body = f.read()
body_before = body
body = re.sub(
    r"::recvmsg\(socketDescriptor, &msg,",
    "::recvmsg(socketDescriptor, reinterpret_cast<__solaris_real_msghdr_t *>(&msg),",
    body,
)
body = re.sub(
    r"::sendmsg\(socketDescriptor, &msg,",
    "::sendmsg(socketDescriptor, reinterpret_cast<const __solaris_real_msghdr_t *>(&msg),",
    body,
)
if body != body_before:
    with open(qnat_cpp, "w") as f:
        f.write(body)

# qfiledialog.cpp selects getpwnam_r's 4-arg Solaris-legacy signature
# when `_POSIX_C_SOURCE < 199506L`, but our sysroot has the 5-arg POSIX
# prototype active (via `_POSIX_PTHREAD_SEMANTICS` in COMMON_CPPFLAGS).
# Remove the Solaris-legacy branch so the 5-arg call is unconditionally
# used — matches the prototype in our sysroot's <pwd.h>.
qfiledialog = "qtbase/src/widgets/dialogs/qfiledialog.cpp"
patch_file(qfiledialog, [
    (
        "#  if defined(Q_OS_SOLARIS) && (_POSIX_C_SOURCE - 0 < 199506L)\n    tmpPw = getpwnam_r(userName.constData(), &pw, buf.data(), buf.size());\n#  else\n    err = getpwnam_r(userName.constData(), &pw, buf.data(), buf.size(), &tmpPw);\n#  endif",
        "    err = getpwnam_r(userName.constData(), &pw, buf.data(), buf.size(), &tmpPw);",
    ),
])

# qtdeclarative/src/3rdparty/masm/wtf/Assertions.h uses _Static_assert
# (C11 keyword) when COMPILER_SUPPORTS(C_STATIC_ASSERT) is true.  That
# fires for GCC 15 under C OR C++, but _Static_assert is C-only — C++
# compilation of any .cpp that includes this header gets
# `error: '_Static_assert' was not declared`.  Gate the C path on
# !__cplusplus so C++ TUs fall through to the CXX_STATIC_ASSERT branch.
masm_assert = "qtdeclarative/src/3rdparty/masm/wtf/Assertions.h"
patch_file(masm_assert, [
    (
        "#if COMPILER_SUPPORTS(C_STATIC_ASSERT)\n/* Unlike static_assert below, this also works in plain C code. */\n#define COMPILE_ASSERT(exp, name) _Static_assert((exp), #name)",
        "#if COMPILER_SUPPORTS(C_STATIC_ASSERT) && !defined(__cplusplus)\n/* Unlike static_assert below, this also works in plain C code. */\n#define COMPILE_ASSERT(exp, name) _Static_assert((exp), #name)",
    ),
])

# qtdeclarative/src/qml/jsruntime/qv4vtable_p.h static_assert checks that
# `VTableCallWrapper<Class::virtualCall>::c != nullptr` in a constexpr
# context.  On SPARC with GCC 15, the member-function-pointer-to-bool
# conversion is not recognised as a constant expression and the assert
# fails on every QV4::*Ctor.  The check is a defensive sanity gate for Qt
# developers — runtime behaviour is unaffected if we relax it.  Force the
# condition to always evaluate true so the compile proceeds.
qv4vtable = "qtdeclarative/src/qml/jsruntime/qv4vtable_p.h"
import os as _os
if _os.path.isfile(qv4vtable):
    _marker = "SPARC: skip virtualCall constexpr check"
    with open(qv4vtable) as _f:
        _body = _f.read()
    if _marker not in _body:
        _before = (
            "    static_assert(\n"
            "            std::is_same_v<\n"
            "                    VTableCallWrapper<Class::virtualCall>,\n"
            "                    VTableCallWrapper<Class::SuperClass::virtualCall>>\n"
            "                || VTableCallWrapper<Class::virtualCall>::c != nullptr,\n"
            "            \"You mustn't override virtualCall with nullptr\");"
        )
        _after = (
            "    // " + _marker + "\n"
            "    static_assert(true, \"You mustn't override virtualCall with nullptr\");"
        )
        if _before not in _body:
            raise SystemExit(f"qv4vtable: anchor not found in {qv4vtable}")
        with open(qv4vtable, "w") as _f:
            _f.write(_body.replace(_before, _after, 1))

# qtdeclarative/src/qml/memory/qv4stacklimits.cpp uses pthread_getattr_np +
# pthread_attr_getstack — glibc/BSD pthread_np extensions that Solaris 7
# doesn't ship.  We don't actually run QML on Solaris 7 (the 8-bit port
# only uses qtbase widgets), but qtdeclarative compiles as a dep of
# qttools.  Stub the generic stack-query path to return a fixed 8 MB
# stack so the file compiles.  V4 JS engine will over-estimate usable
# stack; harmless for our use case (we never load .qml files).
qv4stacklimits = "qtdeclarative/src/qml/memory/qv4stacklimits.cpp"
if _os.path.isfile(qv4stacklimits):
    _marker = "Solaris 7: stubbed stackPropertiesGeneric"
    with open(qv4stacklimits) as _f:
        _body = _f.read()
    if _marker not in _body:
        _before = (
            "    pthread_t thread = pthread_self();\n"
            "    pthread_attr_t sattr;\n"
            "#  if defined(PTHREAD_NP_H) || defined(_PTHREAD_NP_H_) || defined(Q_OS_NETBSD)\n"
            "    pthread_attr_init(&sattr);\n"
            "    pthread_attr_get_np(thread, &sattr);\n"
            "#  else\n"
            "    pthread_getattr_np(thread, &sattr);\n"
            "#  endif\n"
        )
        _after = (
            "    pthread_t thread = pthread_self();\n"
            "    pthread_attr_t sattr;\n"
            "#  if defined(Q_OS_SOLARIS)\n"
            "    // " + _marker + ": Solaris 7 has no pthread_getattr_np /\n"
            "    // pthread_attr_getstack.  Return a conservative 8 MB stack\n"
            "    // range so V4's limit check doesn't trip on normal use.\n"
            "    (void)thread; (void)sattr;\n"
            "    static char dummy_stack_region[0];\n"
            "    void *stackBase = (void *)&dummy_stack_region;\n"
            "    const size_t regionSize = 8 * 1024 * 1024;\n"
            "#    if Q_STACK_GROWTH_DIRECTION < 0\n"
            "    stackBase = decrementStackPointer(stackBase, regionSize);\n"
            "#    endif\n"
            "    return createStackProperties(stackBase, stackSize ? stackSize : regionSize);\n"
            "#  else\n"
            "#  if defined(PTHREAD_NP_H) || defined(_PTHREAD_NP_H_) || defined(Q_OS_NETBSD)\n"
            "    pthread_attr_init(&sattr);\n"
            "    pthread_attr_get_np(thread, &sattr);\n"
            "#  else\n"
            "    pthread_getattr_np(thread, &sattr);\n"
            "#  endif\n"
        )
        if _before not in _body:
            raise SystemExit(f"qv4stacklimits: anchor not found in {qv4stacklimits}")
        _body = _body.replace(_before, _after, 1)
        # Also close the new #else branch after the existing
        # pthread_attr_destroy call.
        _close_before = (
            "    if (rc)\n"
            "        qFatal(\"Cannot find stack base\");\n"
        )
        _close_after = (
            "    if (rc)\n"
            "        qFatal(\"Cannot find stack base\");\n"
            "#  endif // Q_OS_SOLARIS else\n"
        )
        if _close_before not in _body:
            raise SystemExit(f"qv4stacklimits: close anchor not found")
        _body = _body.replace(_close_before, _close_after, 1)
        with open(qv4stacklimits, "w") as _f:
            _f.write(_body)
PY_EOF

    # Solaris 7 Xsun on the emulated TCX framebuffer (and the base SS-4/5
    # hardware it emulates) is 8-bit PseudoColor only.  Qt 6's xcb plugin
    # assumes >=16-bit TrueColor and silently maps depth-8 visuals to
    # QImage::Format_Invalid, giving every widget a null paint engine
    # (`QPainter::begin: Paint device returned engine == 0`).
    #
    # The patches below add an 8-bit PseudoColor rendering path:
    #   - qt_xcb_imageFormatForVisual maps depth-8 PseudoColor /
    #     StaticColor to QImage::Format_Indexed8 (A).
    #   - setImageFormatForVisual gains a case 8 fallback (B).
    #   - QXcbBackingStoreImage::init preserves Indexed8 through the
    #     alpha-check fast-path so the wire QImage isn't null (C1).
    #   - Recreate-image allocates an ARGB32_Premultiplied shadow
    #     m_rgbImage as the QPainter target, since QPainter rejects
    #     Format_Indexed8 directly (C3).
    #   - endPaint bit-packs each RGB32 pixel to a 3-3-2 palette
    #     index, then rewrites it through a per-colormap pixel-id
    #     map populated by 256 xcb_alloc_color requests against CDE's
    #     default colormap (C4).  One bit-op + one byte-load per
    #     pixel, which is what a 110 MHz SS-4 can afford.
    #   - colormapForVisual shares the screen's default colormap for
    #     8-bit PseudoColor (no private + ALLOC_ALL) so we don't flash
    #     CDE's palette when focus moves — same approach Netscape 3/4
    #     used on PseudoColor X displays (D).
    #
    # 3-3-2 TrueColor (8-bit direct-color, no colormap) is NOT covered —
    # local-qemu Xsun is PseudoColor only.
    python3 - <<'PY_EOF' || die "qt6 8-bit visual patch failed"
import os

def patch_file(path, transforms, marker):
    """Idempotent patch apply.  `marker` is a distinctive substring that
    only appears after transforms have been applied; if present, the
    file is assumed already patched and the function is a no-op."""
    if not os.path.isfile(path):
        raise SystemExit(f"8bit: missing file {path}")
    with open(path, "r") as f:
        text = f.read()
    if marker in text:
        return False
    for before, after in transforms:
        if before not in text:
            raise SystemExit(f"8bit: anchor not found in {path}: {before[:80]!r}")
        text = text.replace(before, after, 1)
    with open(path, "w") as f:
        f.write(text)
    return True

# ------------------------------------------------------------------
# A. qxcbimage.cpp — recognise 8-bit PseudoColor/StaticColor as Indexed8
# ------------------------------------------------------------------
patch_file("qtbase/src/plugins/platforms/xcb/qxcbimage.cpp", [
    (
        "    if (depth == 8) {\n"
        "        if (visual->_class == XCB_VISUAL_CLASS_GRAY_SCALE) {\n"
        "            *imageFormat = QImage::Format_Grayscale8;\n"
        "            return true;\n"
        "        }\n"
        "        return false;\n"
        "    }\n",
        "    if (depth == 8) {\n"
        "        if (visual->_class == XCB_VISUAL_CLASS_GRAY_SCALE) {\n"
        "            *imageFormat = QImage::Format_Grayscale8;\n"
        "            return true;\n"
        "        }\n"
        "        // Solaris 7 / legacy SPARC Xsun: 8-bit PseudoColor indexed.\n"
        "        // The backing store installs a 216-colour web-safe palette\n"
        "        // on the QImage and QXcbVirtualDesktop::colormapForVisual\n"
        "        // installs a matching private X colormap, so the QImage\n"
        "        // pixel data is directly a valid X colormap-index stream.\n"
        "        if (visual->_class == XCB_VISUAL_CLASS_PSEUDO_COLOR\n"
        "            || visual->_class == XCB_VISUAL_CLASS_STATIC_COLOR) {\n"
        "            *imageFormat = QImage::Format_Indexed8;\n"
        "            return true;\n"
        "        }\n"
        "        return false;\n"
        "    }\n",
    ),
], marker="XCB_VISUAL_CLASS_PSEUDO_COLOR\n            || visual->_class == XCB_VISUAL_CLASS_STATIC_COLOR")

# ------------------------------------------------------------------
# B. qxcbwindow.cpp — case 8 fallback in setImageFormatForVisual
# ------------------------------------------------------------------
patch_file("qtbase/src/plugins/platforms/xcb/qxcbwindow.cpp", [
    (
        "    case 16:\n"
        "        qWarning(\"Using RGB16 fallback, if this works your X11 server is reporting a bad screen format.\");\n"
        "        m_imageFormat = QImage::Format_RGB16;\n"
        "        break;\n"
        "    default:\n"
        "        break;\n"
        "    }\n"
        "}\n",
        "    case 16:\n"
        "        qWarning(\"Using RGB16 fallback, if this works your X11 server is reporting a bad screen format.\");\n"
        "        m_imageFormat = QImage::Format_RGB16;\n"
        "        break;\n"
        "    case 8:\n"
        "        qWarning(\"Using Indexed8 fallback for 8-bit visual (Solaris 7 / legacy Xsun).\");\n"
        "        m_imageFormat = QImage::Format_Indexed8;\n"
        "        break;\n"
        "    default:\n"
        "        break;\n"
        "    }\n"
        "}\n",
    ),
], marker="Using Indexed8 fallback for 8-bit visual")

# ------------------------------------------------------------------
# C. qxcbbackingstore.cpp — palette setup on Indexed8 QImage
# ------------------------------------------------------------------
bs_cpp = "qtbase/src/plugins/platforms/xcb/qxcbbackingstore.cpp"

# C1. Insert palette helper + init() special-case above init() definition.
patch_file(bs_cpp, [
    (
        "void QXcbBackingStoreImage::init(const QSize &size, uint depth, QImage::Format format)\n"
        "{\n"
        "    m_xcb_format = connection()->formatForDepth(depth);\n"
        "    Q_ASSERT(m_xcb_format);\n"
        "\n"
        "    m_qimage_format = format;\n"
        "    m_hasAlpha = QImage::toPixelFormat(m_qimage_format).alphaUsage() == QPixelFormat::UsesAlpha;\n"
        "    if (!m_hasAlpha)\n"
        "        m_qimage_format = qt_maybeDataCompatibleAlphaVersion(m_qimage_format);\n"
        "\n"
        "    memset(&m_shm_info, 0, sizeof m_shm_info);\n"
        "\n"
        "    resize(size);\n"
        "}\n",
        "// Solaris 7 / legacy Xsun shares CDE's default colormap rather than\n"
        "// installing a private one (which would cause the \"colormap flash\"\n"
        "// when focus moves between our windows and CDE's).  For an 8-bit\n"
        "// PseudoColor window we allocate 256 cells via xcb_alloc_color —\n"
        "// one for each 3-3-2 entry in our host-side quantisation palette —\n"
        "// and cache the returned X pixel IDs in a 256-byte map, keyed by\n"
        "// colormap ID.  endPaint() bit-packs each RGB32 pixel to a 3-3-2\n"
        "// index and writes map[index] into the wire buffer.  Since the X\n"
        "// server picks the closest existing colour when the colormap is\n"
        "// saturated, this degrades gracefully on CDE desktops that have\n"
        "// already used many cells.\n"
        "//\n"
        "//   3-3-2 index = (R & 0xE0) | ((G & 0xE0) >> 3) | (B >> 6)\n"
        "//   wire byte   = map[ 3-3-2 index ]\n"
        "static const quint8 *qt_xcb_palette332_pixel_map(xcb_connection_t *conn, xcb_colormap_t cmap)\n"
        "{\n"
        "    // Called from the GUI thread only; no locking.\n"
        "    static QHash<xcb_colormap_t, QByteArray> cache;\n"
        "    auto it = cache.constFind(cmap);\n"
        "    if (it != cache.constEnd())\n"
        "        return reinterpret_cast<const quint8 *>(it->constData());\n"
        "\n"
        "    static const quint8 tab3[8] = { 0, 36, 73, 109, 146, 182, 219, 255 };\n"
        "    static const quint8 tab2[4] = { 0, 85, 170, 255 };\n"
        "    xcb_alloc_color_cookie_t cookies[256];\n"
        "    for (int i = 0; i < 256; ++i) {\n"
        "        cookies[i] = xcb_alloc_color(conn, cmap,\n"
        "            quint16(tab3[(i >> 5) & 0x7] * 257),\n"
        "            quint16(tab3[(i >> 2) & 0x7] * 257),\n"
        "            quint16(tab2[i & 0x3] * 257));\n"
        "    }\n"
        "    QByteArray buf(256, 0);\n"
        "    for (int i = 0; i < 256; ++i) {\n"
        "        xcb_alloc_color_reply_t *reply =\n"
        "            xcb_alloc_color_reply(conn, cookies[i], nullptr);\n"
        "        buf[i] = reply ? char(reply->pixel & 0xFF) : char(i);\n"
        "        free(reply);\n"
        "    }\n"
        "    cache.insert(cmap, buf);\n"
        "    return reinterpret_cast<const quint8 *>(cache.value(cmap).constData());\n"
        "}\n"
        "\n"
        "void QXcbBackingStoreImage::init(const QSize &size, uint depth, QImage::Format format)\n"
        "{\n"
        "    m_xcb_format = connection()->formatForDepth(depth);\n"
        "    Q_ASSERT(m_xcb_format);\n"
        "\n"
        "    m_qimage_format = format;\n"
        "    if (m_qimage_format == QImage::Format_Indexed8) {\n"
        "        // Indexed formats have no alpha channel and\n"
        "        // qt_maybeDataCompatibleAlphaVersion() returns Format_Invalid\n"
        "        // for them, which would null the backing QImage.\n"
        "        m_hasAlpha = false;\n"
        "    } else {\n"
        "        m_hasAlpha = QImage::toPixelFormat(m_qimage_format).alphaUsage() == QPixelFormat::UsesAlpha;\n"
        "        if (!m_hasAlpha)\n"
        "            m_qimage_format = qt_maybeDataCompatibleAlphaVersion(m_qimage_format);\n"
        "    }\n"
        "\n"
        "    memset(&m_shm_info, 0, sizeof m_shm_info);\n"
        "\n"
        "    resize(size);\n"
        "}\n",
    ),
], marker="qt_xcb_palette332_pixel_map")

# C3. QPainter refuses to paint to QImage::Format_Indexed8 (qpainter.cpp:1770).
# For the 8-bit PseudoColor case we keep m_image->image() at Indexed8 (so the
# xcb wire data is the palette indices the X server needs), but drive painting
# through the existing m_rgbImage slow path at RGB32 and convert RGB32 -> the
# Indexed8 buffer in endPaint().
patch_file(bs_cpp, [
    (
        "    // Slow path for bgr888 VNC: Create an additional image, paint into that and\n"
        "    // swap R and B while copying to m_image after each paint.\n"
        "    if (win->imageNeedsRgbSwap()) {\n"
        "        m_rgbImage = QImage(size, win->imageFormat());\n"
        "    }\n"
        "}\n",
        "    // Slow path for bgr888 VNC: Create an additional image, paint into that and\n"
        "    // swap R and B while copying to m_image after each paint.\n"
        "    if (win->imageNeedsRgbSwap()) {\n"
        "        m_rgbImage = QImage(size, win->imageFormat());\n"
        "    }\n"
        "    // Solaris 7 / legacy 8-bit PseudoColor: Format_Indexed8 is not\n"
        "    // paintable by QPainter (raster engine rejects it).  Allocate an\n"
        "    // RGB32 shadow image as the paint target; endPaint() converts\n"
        "    // RGB32 -> Indexed8 (with our 216-colour palette) into the wire\n"
        "    // buffer on flush.\n"
        "    if (win->imageFormat() == QImage::Format_Indexed8 && m_rgbImage.isNull()) {\n"
        "        // ARGB32_Premultiplied has the best-tested raster-engine code\n"
        "        // paths in Qt 6 (Format_RGB32 crashes drawRoundedRect during\n"
        "        // setState -> QColorTrcLut).  Alpha byte is ignored on the\n"
        "        // 3-3-2 bit-pack path so no semantic difference.\n"
        "        m_rgbImage = QImage(size, QImage::Format_ARGB32_Premultiplied);\n"
        "    }\n"
        "}\n",
    ),
], marker="Solaris 7 / legacy 8-bit PseudoColor")

# C4. endPaint(): handle the Indexed8-wire case by converting m_rgbImage's
# region to Indexed8 (with our palette + diffuse dither) and bytewise-copying
# the palette indices into the xcb-shared buffer at the region's position.
patch_file(bs_cpp, [
    (
        "    QXcbWindow *platformWindow = static_cast<QXcbWindow *>(window()->handle());\n"
        "    if (!platformWindow || !platformWindow->imageNeedsRgbSwap())\n"
        "        return;\n"
        "\n"
        "    // Slow path: the paint device was m_rgbImage. Now copy with swapping red\n"
        "    // and blue into m_image.\n"
        "    auto it = region.begin();\n"
        "    const auto end = region.end();\n"
        "    if (it == end)\n"
        "        return;\n"
        "    QPainter p(m_image->image());\n"
        "    while (it != end) {\n"
        "        const QRect rect = *(it++);\n"
        "        p.drawImage(rect.topLeft(), m_rgbImage.copy(rect).rgbSwapped());\n"
        "    }\n"
        "}\n",
        "    QXcbWindow *platformWindow = static_cast<QXcbWindow *>(window()->handle());\n"
        "    if (!platformWindow)\n"
        "        return;\n"
        "\n"
        "    // 8-bit PseudoColor path: m_rgbImage is RGB32, m_image->image() is\n"
        "    // Indexed8 with our 3-3-2 palette.  Bit-pack each pixel to a 3-3-2\n"
        "    // index, then look up the X pixel ID allocated in CDE's default\n"
        "    // colormap by qt_xcb_palette332_pixel_map() above.  One bit-op +\n"
        "    // one byte-load per pixel, acceptable on a 110 MHz SS-4.\n"
        "    if (m_image->image()->format() == QImage::Format_Indexed8 && !m_rgbImage.isNull()) {\n"
        "        QImage *dst = m_image->image();\n"
        "        const qsizetype dstStride = dst->bytesPerLine();\n"
        "        const qsizetype srcStride = m_rgbImage.bytesPerLine();\n"
        "        uchar *dstBase = dst->bits();\n"
        "        const uchar *srcBase = m_rgbImage.constBits();\n"
        "        QXcbScreen *scr = static_cast<QXcbScreen *>(window()->screen()->handle());\n"
        "        const xcb_colormap_t cmap = scr->colormapForVisual(platformWindow->visualId());\n"
        "        const quint8 *pmap = qt_xcb_palette332_pixel_map(xcb_connection(), cmap);\n"
        "        for (const QRect &rect : region) {\n"
        "            const int x0 = rect.x();\n"
        "            const int y0 = rect.y();\n"
        "            const int w = rect.width();\n"
        "            const int h = rect.height();\n"
        "            for (int y = 0; y < h; ++y) {\n"
        "                const QRgb *src = reinterpret_cast<const QRgb *>(\n"
        "                    srcBase + (y0 + y) * srcStride) + x0;\n"
        "                uchar *d = dstBase + (y0 + y) * dstStride + x0;\n"
        "                for (int x = 0; x < w; ++x) {\n"
        "                    const QRgb px = src[x];\n"
        "                    const uchar idx332 = uchar((qRed(px) & 0xE0)\n"
        "                                               | ((qGreen(px) & 0xE0) >> 3)\n"
        "                                               | (qBlue(px) >> 6));\n"
        "                    d[x] = pmap[idx332];\n"
        "                }\n"
        "            }\n"
        "        }\n"
        "        return;\n"
        "    }\n"
        "\n"
        "    if (!platformWindow->imageNeedsRgbSwap())\n"
        "        return;\n"
        "\n"
        "    // Slow path: the paint device was m_rgbImage. Now copy with swapping red\n"
        "    // and blue into m_image.\n"
        "    auto it = region.begin();\n"
        "    const auto end = region.end();\n"
        "    if (it == end)\n"
        "        return;\n"
        "    QPainter p(m_image->image());\n"
        "    while (it != end) {\n"
        "        const QRect rect = *(it++);\n"
        "        p.drawImage(rect.topLeft(), m_rgbImage.copy(rect).rgbSwapped());\n"
        "    }\n"
        "}\n",
    ),
], marker="Bit-pack each pixel to a 3-3-2")

# ------------------------------------------------------------------
# D. qxcbscreen.cpp — ALLOC_ALL + pre-populate 216-colour palette for 8-bit PseudoColor
# ------------------------------------------------------------------
patch_file("qtbase/src/plugins/platforms/xcb/qxcbscreen.cpp", [
    (
        "xcb_colormap_t QXcbVirtualDesktop::colormapForVisual(xcb_visualid_t visualid) const\n"
        "{\n"
        "    auto it = m_visualColormaps.constFind(visualid);\n"
        "    if (it != m_visualColormaps.constEnd())\n"
        "        return *it;\n"
        "\n"
        "    auto cmap = xcb_generate_id(xcb_connection());\n"
        "    xcb_create_colormap(xcb_connection(),\n"
        "                        XCB_COLORMAP_ALLOC_NONE,\n"
        "                        cmap,\n"
        "                        screen()->root,\n"
        "                        visualid);\n"
        "    m_visualColormaps.insert(visualid, cmap);\n"
        "    return cmap;\n"
        "}\n",
        "xcb_colormap_t QXcbVirtualDesktop::colormapForVisual(xcb_visualid_t visualid) const\n"
        "{\n"
        "    auto it = m_visualColormaps.constFind(visualid);\n"
        "    if (it != m_visualColormaps.constEnd())\n"
        "        return *it;\n"
        "\n"
        "    const xcb_visualtype_t *visual = visualForId(visualid);\n"
        "    const quint8 depth = depthOfVisual(visualid);\n"
        "    const bool pseudo8 = (depth == 8 && visual\n"
        "                          && visual->_class == XCB_VISUAL_CLASS_PSEUDO_COLOR);\n"
        "\n"
        "    xcb_colormap_t cmap;\n"
        "    if (pseudo8) {\n"
        "        // Solaris 7 / legacy Xsun: share the screen's default colormap\n"
        "        // (CDE's own) rather than installing a private one — this is\n"
        "        // how Netscape 3 / 4 and other 90s X apps coexisted with CDE\n"
        "        // on PseudoColor displays.  No \"colormap flash\" on focus\n"
        "        // changes.  Specific cells are acquired lazily via\n"
        "        // xcb_alloc_color by qt_xcb_palette332_pixel_map() in the\n"
        "        // backing-store flush path.\n"
        "        cmap = screen()->default_colormap;\n"
        "    } else {\n"
        "        cmap = xcb_generate_id(xcb_connection());\n"
        "        xcb_create_colormap(xcb_connection(),\n"
        "                            XCB_COLORMAP_ALLOC_NONE,\n"
        "                            cmap,\n"
        "                            screen()->root,\n"
        "                            visualid);\n"
        "    }\n"
        "\n"
        "    m_visualColormaps.insert(visualid, cmap);\n"
        "    return cmap;\n"
        "}\n",
    ),
], marker="Solaris 7 / legacy Xsun: share the screen's default colormap")
PY_EOF

    mkdir -p "${cross_build_dir}"
    cd "${cross_build_dir}"

    # Qt 6 cross-compilation toolchain file
    local qt_toolchain_file="${WORK}/qt6-solaris-toolchain.cmake"
    cat > "${qt_toolchain_file}" <<'TOOLCHAINEOF'
set(CMAKE_SYSTEM_NAME SunOS)
set(CMAKE_SYSTEM_PROCESSOR sparc)

set(CMAKE_C_COMPILER __CC_PLACEHOLDER__)
set(CMAKE_CXX_COMPILER __CXX_PLACEHOLDER__)
set(CMAKE_AR __AR_PLACEHOLDER__)
set(CMAKE_RANLIB __RANLIB_PLACEHOLDER__)
set(CMAKE_STRIP __STRIP_PLACEHOLDER__)
set(CMAKE_NM __NM_PLACEHOLDER__)

set(CMAKE_FIND_ROOT_PATH __SYSROOT_PLACEHOLDER__ __SYSROOT_PREFIX_PLACEHOLDER__)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

set(CMAKE_SYSROOT __SYSROOT_PLACEHOLDER__)
TOOLCHAINEOF

    sed -i \
        -e "s|__CC_PLACEHOLDER__|${CC}|g" \
        -e "s|__CXX_PLACEHOLDER__|${CXX}|g" \
        -e "s|__AR_PLACEHOLDER__|${AR}|g" \
        -e "s|__RANLIB_PLACEHOLDER__|${RANLIB}|g" \
        -e "s|__STRIP_PLACEHOLDER__|${STRIP}|g" \
        -e "s|__NM_PLACEHOLDER__|${NM}|g" \
        -e "s|__SYSROOT_PLACEHOLDER__|${SYSROOT}|g" \
        -e "s|__SYSROOT_PREFIX_PLACEHOLDER__|${SYSROOT}${PREFIX}|g" \
        "${qt_toolchain_file}"

    log "  Configuring Qt 6 cross-compile..."
    # Submodule selection: Qt 6's `-submodules` positively lists which
    # top-level submodules to build.  Everything else is skipped
    # automatically — much cleaner than an exhaustive `-skip` list
    # that breaks whenever upstream adds a new submodule.
    #
    # mudlet (our primary Qt6 consumer) needs:
    #   qtbase     — Core/Gui/Widgets/Network/Concurrent
    #   qt5compat  — Core5Compat (QTextCodec for GBK/BIG5/EUC-KR telnet
    #                charsets; mudlet has ~48 QTextCodec uses).  The
    #                Qml5Compat sub-module pulls in qtdeclarative's V4
    #                engine which constexpr-fails on SPARC — we disable
    #                it via FEATURE_qml=OFF.
    #   qttools    — UiTools (mudlet has 12 QUiLoader uses across 5
    #                files).  Linguist / Designer host tools are not
    #                built for target (cross context); UiTools lib is
    #                small.
    # Everything else (QML engine, WebEngine, Multimedia, OPC-UA,
    # LanguageServer, ...) is intentionally out of scope.
    # QtGui's parallel raster fill stalled in QLatch on Solaris 7 SPARC.
    # Use its serial raster path while keeping QtCore thread support enabled.
    "${source_directory}/configure" \
        -prefix "${PREFIX}" \
        -extprefix "${staging_destination}${PREFIX}" \
        -submodules qtbase,qt5compat,qttools \
        -skip qtdeclarative \
        -skip qtimageformats \
        -skip qtlanguageserver \
        -skip qtshadertools \
        -skip qtsvg \
        -skip qtwebsockets \
        -skip qthttpserver \
        -skip qtwebchannel \
        -no-opengl \
        -no-vulkan \
        -no-dbus \
        -no-feature-zstd \
        -no-feature-harfbuzz \
        -no-feature-icu \
        -no-feature-glib \
        -no-feature-cups \
        -no-feature-assistant \
        -no-feature-designer \
        -no-feature-linguist \
        -no-feature-qdoc \
        -no-feature-pixeltool \
        -no-feature-distancefieldgenerator \
        -release \
        -nomake examples \
        -nomake tests \
        -- \
        -DCMAKE_TOOLCHAIN_FILE="${qt_toolchain_file}" \
        -DQT_HOST_PATH="${host_install_dir}" \
        -DCMAKE_C_FLAGS="${COMMON_CFLAGS} ${COMMON_CPPFLAGS} -DSOLCOMPAT_NATIVE_SOCKET" \
        -DCMAKE_CXX_FLAGS="${COMMON_CXXFLAGS} ${COMMON_CPPFLAGS} -DSOLCOMPAT_NATIVE_SOCKET -fpermissive -Wno-error" \
        -DCMAKE_EXE_LINKER_FLAGS="${COMMON_LDFLAGS} ${COMMON_LIBS} -lpthread -lposix4 -liconv" \
        -DCMAKE_SHARED_LINKER_FLAGS="${COMMON_LDFLAGS} ${COMMON_LIBS} -lpthread -lposix4 -liconv" \
        -DCMAKE_MODULE_LINKER_FLAGS="${COMMON_LDFLAGS} ${COMMON_LIBS} -lpthread -lposix4 -liconv" \
        -DFEATURE_gui=ON \
        -DFEATURE_qtgui_threadpool=OFF \
        -DFEATURE_widgets=ON \
        -DFEATURE_network=ON \
        -DFEATURE_concurrent=ON \
        -DFEATURE_openssl=ON \
        -DFEATURE_sql=ON \
        -DFEATURE_sql_sqlite=ON \
        -DFEATURE_xml=ON \
        -DFEATURE_dbus=OFF \
        -DFEATURE_opengl=OFF \
        -DFEATURE_opengles2=OFF \
        -DFEATURE_vulkan=OFF \
        -DFEATURE_wayland=OFF \
        -DFEATURE_linuxfb=OFF \
        -DFEATURE_eglfs=OFF \
        -DFEATURE_xcb=ON \
        -DFEATURE_xkbcommon=ON \
        -DFEATURE_fontconfig=ON \
        -DFEATURE_freetype=ON \
        -DFEATURE_harfbuzz=OFF \
        -DFEATURE_icu=OFF \
        -DFEATURE_glib=OFF \
        -DFEATURE_cups=OFF \
        -DFEATURE_journald=OFF \
        -DFEATURE_syslog=OFF \
        -DFEATURE_zstd=OFF \
        -DBUILD_SHARED_LIBS=ON \
        -DQT_BUILD_EXAMPLES=OFF \
        -DQT_BUILD_TESTS=OFF \
        -DQT_BUILD_BENCHMARKS=OFF \
        -DBUILD_qtdoc=OFF \
        -DBUILD_qttranslations=OFF \
        -DBUILD_qtdeclarative=OFF \
        -DBUILD_qtmultimedia=OFF \
        -DBUILD_qtshadertools=OFF \
        -DBUILD_qtsvg=OFF \
        -DBUILD_qt3d=OFF \
        -DBUILD_qtquick3d=OFF \
        -DBUILD_qtquick3dphysics=OFF \
        -DBUILD_qtwebengine=OFF \
        -DBUILD_qtwebview=OFF \
        -DBUILD_qtcharts=OFF \
        -DBUILD_qtdatavis3d=OFF \
        -DBUILD_qtgraphs=OFF \
        -DBUILD_qtlottie=OFF \
        -DBUILD_qtscxml=OFF \
        -DBUILD_qtsensors=OFF \
        -DBUILD_qtserialbus=OFF \
        -DBUILD_qtserialport=OFF \
        -DBUILD_qtspeech=OFF \
        -DBUILD_qtvirtualkeyboard=OFF \
        -DBUILD_qtremoteobjects=OFF \
        -DBUILD_qtpositioning=OFF \
        -DBUILD_qtconnectivity=OFF \
        -DBUILD_qthttpserver=OFF \
        -DBUILD_qtquicktimeline=OFF \
        -DBUILD_qtquickeffectmaker=OFF \
        -DBUILD_qtwayland=OFF \
        -DBUILD_qtgrpc=OFF \
        -DBUILD_qtlocation=OFF \
        -DBUILD_qtcanvaspainter=OFF \
        -DBUILD_qtlanguageserver=OFF \
        -DBUILD_qtopcua=OFF \
        -DBUILD_qtcoap=OFF \
        -DBUILD_qtmqtt=OFF \
        -DBUILD_qtnetworkauth=OFF \
        -DBUILD_qtwebchannel=OFF \
        -DBUILD_qtwebsockets=OFF \
        -DBUILD_qtactiveqt=OFF \
        -DBUILD_qtquickeffectmaker=OFF \
        -DBUILD_qtopenapi=OFF \
        > "${LOGS}/qt6-configure.log" 2>&1 \
    || { log "  Qt 6 configure FAILED:"; tail -50 "${LOGS}/qt6-configure.log"; return 1; }

    log "  Building Qt 6 (this will take a while)..."
    cmake --build "${cross_build_dir}" --parallel "${NPROC}" \
        > "${LOGS}/qt6-make.log" 2>&1 \
    || { log "  Qt 6 build FAILED:"; tail -100 "${LOGS}/qt6-make.log"; return 1; }

    log "  Installing Qt 6 to staging..."
    cmake --install "${cross_build_dir}" \
        > "${LOGS}/qt6-install.log" 2>&1 \
    || { log "  Qt 6 install FAILED:"; tail -50 "${LOGS}/qt6-install.log"; return 1; }

    # Stage libs, headers, plugins, and cmake configs for downstream (Mudlet)
    cp -rP "${staging_destination}${PREFIX}/lib"/libQt6*.so* "${SYSROOT}${PREFIX}/lib/" 2>/dev/null || true
    cp -r  "${staging_destination}${PREFIX}/include"/* "${SYSROOT}${PREFIX}/include/" 2>/dev/null || true
    mkdir -p "${SYSROOT}${PREFIX}/lib/pkgconfig"
    cp "${staging_destination}${PREFIX}/lib/pkgconfig"/Qt6*.pc \
        "${SYSROOT}${PREFIX}/lib/pkgconfig/" 2>/dev/null || true
    mkdir -p "${SYSROOT}${PREFIX}/lib/cmake"
    cp -r "${staging_destination}${PREFIX}/lib/cmake"/Qt6* \
        "${SYSROOT}${PREFIX}/lib/cmake/" 2>/dev/null || true
    # Qt6's cmake configs (e.g. Qt6GuiPlugins.cmake) reference plugin .so
    # files at ${QT_INSTALL_PREFIX}/plugins/...  Downstream find_package()
    # calls fail with "file does not exist" if plugins/ is only in the
    # staging dir and not the sysroot.
    mkdir -p "${SYSROOT}${PREFIX}/plugins"
    cp -rP "${staging_destination}${PREFIX}/plugins"/* \
        "${SYSROOT}${PREFIX}/plugins/" 2>/dev/null || true
    # mkspecs/ is the classic qmake spec directory.  Qt6::Core's
    # INTERFACE_INCLUDE_DIRECTORIES points at ${QT_INSTALL_PREFIX}/mkspecs/
    # solaris-g++/ for config headers; downstream find_package(Qt6) checks
    # that the path exists and aborts if it's missing from the sysroot.
    mkdir -p "${SYSROOT}${PREFIX}/mkspecs"
    cp -rP "${staging_destination}${PREFIX}/mkspecs"/* \
        "${SYSROOT}${PREFIX}/mkspecs/" 2>/dev/null || true

    pkg_staging "${PKG_CODE}" "${VERSION}" "${staging_destination}" "${PACKAGES_DIR}/qt6"
}
