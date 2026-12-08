PKG_CODE="SSTxrnd"
# libXrender 0.9.8+ calls _XEatDataWords from libX11, which doesn't
# exist in Solaris 7's bundled libX11.so.4 (added upstream 2013 for
# CVE-2013-1981 protection). 0.9.7 is the last version pre-dating that
# call and links cleanly against the Solaris 7 libX11.
VERSION="0.9.7"
URL="https://www.x.org/releases/individual/lib/libXrender-${VERSION}.tar.bz2"
SHA256="f9b46b93c9bc15d5745d193835ac9ba2a2b411878fad60c504bbb8f98492bbe6"

build_libxrender() {
    banner "Building: libXrender ${VERSION}"
    local staging_destination="${STAGING}/libxrender"
    local source_directory="${WORK}/libXrender-${VERSION}"
    rm -rf "$staging_destination" "${source_directory}"

    ensure_deps libxrender

    download "${URL}" "${SOURCES}/libXrender-${VERSION}.tar.bz2"
    verify_sha256 "${SOURCES}/libXrender-${VERSION}.tar.bz2" "${SHA256}"
    cd "$WORK" && tar xf "${SOURCES}/libXrender-${VERSION}.tar.bz2"

    # libxrender 0.9.7's bundled config.sub (2014-vintage) doesn't know
    # aarch64 build hosts, so the local-dev/ arm64 native cross-build
    # path fails at `checking build system type` before any pkg-config
    # call. The shipped config.sub is only used to canonicalise --build
    # for autoconf decisions; the cross-compile target (--host) is
    # handled separately. Overlay a recent config.sub from the build
    # container so AC_CANONICAL_BUILD accepts arm64 (and any future host
    # arch we develop on) without changing the cross-build behaviour.
    for fresh_config_sub in /usr/share/automake-1.16/config.sub \
                            /usr/share/misc/config.sub \
                            /usr/share/autoconf/build-aux/config.sub; do
        if [ -f "${fresh_config_sub}" ] && [ -f "${source_directory}/config.sub" ]; then
            cp "${fresh_config_sub}" "${source_directory}/config.sub"
            break
        fi
    done

    # libxrender's configure walks pkg-config for xproto + renderproto +
    # xext. libx11compat ships those .pc files under SYSROOT/opt/sst/lib.
    export PKG_CONFIG_LIBDIR="${SYSROOT}${PREFIX}/lib/pkgconfig:${SYSROOT}/usr/lib/pkgconfig"
    export PKG_CONFIG_SYSROOT_DIR="${SYSROOT}"

    # Solaris 7 X11 headers under /usr/openwin/include — gcc's default
    # search path doesn't include this, so add it explicitly.
    local x11_include="${SYSROOT}/usr/openwin/include"
    local x11_lib="${SYSROOT}/usr/openwin/lib"

    local build_dir="${WORK}/libxrender-build"
    rm -rf "${build_dir}" && mkdir -p "${build_dir}"
    cd "${build_dir}"

    # config.cache pre-answers AC_RUN_IFELSE probes that can't execute
    # SPARC binaries on the Linux build host. Solaris 7 SVR4 semantics:
    # malloc(0) returns NULL, so ac_cv_func_malloc_0_nonnull=no.
    # Pre-answer cross-compile-blind AC_CHECK_FILE probes for the
    # xorg-macros XORG_MANPAGE_SECTIONS manpage path checks. We don't
    # ship Solaris manpages, so answer "no" — empty substs are fine.
    # malloc(0) handled via --enable-malloc0returnsnull=yes below.
    cat > config.cache <<'CACHE'
ac_cv_file__usr_share_man_man3_printf_3=no
ac_cv_file__usr_share_man_man5_attributes_5=no
ac_cv_file__usr_share_man_man7_attributes_7=no
ac_cv_file__usr_share_man_man3_isalpha_3=no
ac_cv_file__usr_share_man_man3_strcpy_3=no
ac_cv_file__usr_share_man_manl_attributes_l=no
CACHE

    log "  Configuring libxrender..."
    "${source_directory}/configure" \
        --host="${TARGET}" \
        --build="${BUILD}" \
        --prefix="${PREFIX}" \
        --cache-file=config.cache \
        --enable-shared \
        --disable-static \
        --enable-malloc0returnsnull=yes \
        --x-includes="${x11_include}" \
        --x-libraries="${x11_lib}" \
        CC="${CC}" \
        AR="${AR}" \
        RANLIB="${RANLIB}" \
        CPPFLAGS="${COMMON_CPPFLAGS} -I${x11_include}" \
        CFLAGS="${COMMON_CFLAGS}" \
        LDFLAGS="${COMMON_LDFLAGS} -L${x11_lib}" \
        LIBS="${COMMON_LIBS}" \
        > "${LOGS}/libxrender-configure.log" 2>&1 \
    || { log "  libxrender configure FAILED:"; tail -40 "${LOGS}/libxrender-configure.log"; return 1; }

    log "  Building libxrender..."
    logged_make "${LOGS}/libxrender-make.log" -j"${NPROC}" || { log "  libxrender make FAILED"; return 1; }

    log "  Installing libxrender..."
    logged_make "${LOGS}/libxrender-install.log" install DESTDIR="${staging_destination}" || return 1

    # Strip the build-host /opt/sysroot-build/usr/openwin/lib path from
    # the embedded RPATH. libtool turns our -L flag into a runtime path
    # which the integrity check (rightly) rejects. Set RPATH to just
    # /opt/sst/lib (which COMMON_LDFLAGS asked for via -R).
    for so in "${staging_destination}${PREFIX}/lib"/libXrender.so*; do
        [ -L "${so}" ] && continue
        [ -f "${so}" ] || continue
        patchelf --set-rpath '/opt/sst/lib' "${so}" 2>/dev/null && \
            log "  patchelf set rpath=/opt/sst/lib on $(basename "${so}")"
    done

    # Stage into sysroot for downstream (libxft, cairo, pango, wxwidgets).
    cp -a "${staging_destination}${PREFIX}/lib"/libXrender*.{a,so}* "${SYSROOT}${PREFIX}/lib/" 2>/dev/null || true
    cp -a "${staging_destination}${PREFIX}/lib/pkgconfig"/xrender.pc "${SYSROOT}${PREFIX}/lib/pkgconfig/" 2>/dev/null || true
    cp -a "${staging_destination}${PREFIX}/include/X11" "${SYSROOT}/usr/openwin/include/" 2>/dev/null || true

    pkg_staging "${PKG_CODE}" "${VERSION}" "${staging_destination}" "${PACKAGES_DIR}/libxrender"
}
