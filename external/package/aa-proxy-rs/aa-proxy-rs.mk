# Pinned to the upstream commit 0001-plain_link-*.patch is made against
# (plain_link: clear text control channel side channel in passthrough,
# MIB2 app <-> radio link without MITM). Move both together; the patch is
# meant as an upstream contribution and goes away once it is merged.
AA_PROXY_RS_VERSION = 35a266dd31d2b2085053963de4ec38cf7b8dd0fe
AA_PROXY_RS_SITE = https://github.com/aa-proxy/aa-proxy-rs.git
AA_PROXY_RS_SITE_METHOD = git

# openssl backend is now compiled in alongside rustls (runtime choice via
# config.toml), so openssl-sys needs to find libssl/libcrypto + headers in
# staging via pkg-config during the cross-build
AA_PROXY_RS_DEPENDENCIES += openssl

# obtain git hashes for aa-proxy-rs and buildroot
BUILDROOT_DIR = $(realpath $(TOPDIR)/..)
BUILDROOT_COMMIT = $(shell git config --global --add safe.directory $(BUILDROOT_DIR) && git -C $(BUILDROOT_DIR) rev-parse HEAD)
AA_PROXY_RS_GIT_DIR = $(realpath $(DL_DIR)/aa-proxy-rs/git)
AA_PROXY_RS_COMMIT = $(shell git config --global --add safe.directory $(AA_PROXY_RS_GIT_DIR) && git -C $(AA_PROXY_RS_GIT_DIR) rev-parse HEAD)

define AA_PROXY_RS_INSTALL_TARGET_CMDS
    $(INSTALL) -D -m 0755 $(@D)/target/$(RUSTC_TARGET_NAME)/release/aa-proxy-rs $(TARGET_DIR)/usr/bin
    $(INSTALL) -D -m 0644 $(@D)/target/release/config.toml $(TARGET_DIR)/etc/aa-proxy-rs/config.toml
    $(INSTALL) -D -m 0755 $(@D)/contrib/S93aa-proxy-rs $(TARGET_DIR)/etc/init.d
endef

# pass git hashes as env variables
AA_PROXY_RS_CARGO_ENV = \
    AA_PROXY_COMMIT="$(AA_PROXY_RS_COMMIT)" \
    BUILDROOT_COMMIT="$(BUILDROOT_COMMIT)" \
    AA_PROXY_BOARD="$(notdir $(patsubst %/,%,$(CONFIG_DIR)))"

# use own toolchain only for RISC-V builds (milkv-duos)
ifeq ($(findstring milkv-duos,$(CONFIG_DIR)),milkv-duos)
# Add our own toolchain to path
AA_PROXY_RS_CARGO_ENV += PATH=/app/buildroot/output/milkv-duos/build/riscv/bin:$(BR_PATH)
endif

# aa-proxy-rs defaults to the wasm-scripting + io-uring features.
# io-uring is intentionally disabled on all platforms for now.
# Keep the guard on the package itself so the options are not selected
# for boards that do not build this package.
# mitm and legacy-usb are cargo features since patch 0031 (default on).
# media, overlay, companion-bt and web-ui are cargo features since patch 0013
# (default on); --no-default-features drops them too, so boards that keep the
# full feature set name them explicitly.
AA_PROXY_RS_FULL_FEATURES = media,overlay,companion-bt,web-ui,bt-audio,mitm,legacy-usb
ifeq ($(BR2_PACKAGE_AA_PROXY_RS),y)
ifeq ($(findstring aaw1-cs317,$(CONFIG_DIR)),aaw1-cs317)
# CS317 (MIB2 build): passthrough only, plain_link instead of WASM hooks.
# Without the mitm feature (patch 0031) there is no TLS code at all (no
# rustls, no OpenSSL, no wasmtime), without legacy-usb no MTP stage
# (Daniel 10.12.2026: "legacy und mitm komplett rausbauen").
# Also without media, overlay, companion-bt and the built-in web UI: the HTTP
# API stays, "/" serves the board's own page (/usr/share/aa-proxy-rs/www).
AA_PROXY_RS_CARGO_BUILD_OPTS += --no-default-features --features five-ghz-only
# Daniel's values instead of the upstream defaults in the image's config.toml
# (one source with S38aa-proxy-tune v6/v7: cs317-defaults.toml, "key = value").
AA_PROXY_RS_CS317_DEFAULTS = $(BR2_EXTERNAL_AA_PROXY_OS_PATH)/board/aaw1-cs317/rootfs_overlay/usr/share/aa-proxy-rs/cs317-defaults.toml
define AA_PROXY_RS_CS317_CONFIG_DEFAULTS
    grep -E '^[a-z_]+[[:space:]]*=' $(AA_PROXY_RS_CS317_DEFAULTS) | while IFS= read -r line; do \
        k=$${line%%[ =]*}; v=$$(echo "$${line#*=}" | sed -E 's/^[[:space:]]+//'); \
        if grep -qE "^[[:space:]]*$$k[[:space:]]*=" $(TARGET_DIR)/etc/aa-proxy-rs/config.toml; then \
            sed -i -E "s|^([[:space:]]*$$k[[:space:]]*=[[:space:]]*).*|\\1$$v|" $(TARGET_DIR)/etc/aa-proxy-rs/config.toml; \
        else \
            echo "$$k = $$v" >> $(TARGET_DIR)/etc/aa-proxy-rs/config.toml; \
        fi; \
    done
endef
AA_PROXY_RS_POST_INSTALL_TARGET_HOOKS += AA_PROXY_RS_CS317_CONFIG_DEFAULTS
else ifeq ($(RUSTC_TARGET_NAME),arm-unknown-linux-gnueabihf)
# disable wasm-scripting on armv6 (wasmtime doesn't support it)
AA_PROXY_RS_CARGO_BUILD_OPTS += --no-default-features --features openssl-backend,$(AA_PROXY_RS_FULL_FEATURES)
else
# keep wasm-scripting, but disable io-uring
AA_PROXY_RS_CARGO_BUILD_OPTS += --no-default-features --features wasm-scripting,openssl-backend,$(AA_PROXY_RS_FULL_FEATURES)
endif
endif

# Sophgo SG2000/SG2002 (Milk-V Duo S) hardware H.264 codec for the video overlay:
# build aa-proxy-rs with the "cvi" feature against libsys/libvenc/libvdec from cvi-mpi
# (see build.rs for CVI_MPI_INC / CVI_MPI_LIB / CVI_MPI_LINK).
ifeq ($(BR2_PACKAGE_AA_PROXY_RS)$(BR2_PACKAGE_CVI_MPI),yy)
AA_PROXY_RS_DEPENDENCIES += cvi-mpi
AA_PROXY_RS_CARGO_ENV += \
    CVI_MPI_INC="$(STAGING_DIR)/usr/include/cvi_mpi" \
    CVI_MPI_LIB="$(STAGING_DIR)/usr/lib"
AA_PROXY_RS_CARGO_BUILD_OPTS += --features cvi
endif

# default config file generator
define AA_PROXY_RS_GENERATE_CONFIG
    cd $(@D) && env PATH=$${PATH}:$(HOST_DIR)/bin cargo run --release --bin generate_config
endef
AA_PROXY_RS_POST_BUILD_HOOKS += AA_PROXY_RS_GENERATE_CONFIG

$(eval $(cargo-package))
