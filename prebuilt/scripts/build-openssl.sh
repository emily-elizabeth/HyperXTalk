#!/bin/bash

set -e

echo "in build-openssl.sh"

source "${BASEDIR}/scripts/platform.inc"
echo "platform = ${PLATFORM}"
source "${BASEDIR}/scripts/lib_versions.inc"
echo "openssl version=${OpenSSL_VERSION}"
#echo "Thirdparty_LIBS_linux=${Thirdparty_LIBS_linux}"

source "${BASEDIR}/scripts/util.inc"



# Grab the source for the library
#if [ ${OpenSSL_VERSION} == "1.1.1" ] ; then
    # otherwise use the old version (1.1.1)
#    OLDV="https://github.com/openssl/openssl/releases/download/OpenSSL_1_1_1v/openssl-1.1.1v.tar.gz"
#else
    # when we can move from 1.1.1 use this url
    #https://github.com/openssl/openssl/releases/download/openssl-4.0.0-alpha1/openssl-4.0.0-alpha1.tar.gz
#    OPENSSL_ROOT="https://github.com/openssl/openssl/releases/download/OpenSSL"
#fi

#OPENSSL_ROOT="https://github.com/openssl/openssl/releases/download/openssl"
#OPENSSL_ROOT="https://www.openssl.org/source/openssl-"
OPENSSL_TGZ="openssl-${OpenSSL_VERSION}.tar.gz"
OPENSSL_SRC="openssl-${OpenSSL_VERSION}"

cd "${BUILDDIR}"

if [ ! -d "${INSTALL_DIR}/../$OPENSSL_SRC" ] ; then
	echo "local openssl directory (${INSTALL_DIR}/../$OPENSSL_SRC) not found"
	if [ ! -e "$OPENSSL_TGZ" ] ; then
		echo "no openssl .gz file found"
#		echo "Fetching OpenSSL source"

        # use this for version 1.1.1
        if [ ${OpenSSL_VERSION} == "1.1.1v" ] ; then
            OPENSSL_URL="https://github.com/openssl/openssl/releases/download/OpenSSL_1_1_1v/openssl-1.1.1v.tar.gz"
        else
        # and this one for newer versions
            OPENSSL_ROOT="https://github.com/openssl/openssl/releases/download/openssl"
            OPENSSL_URL="${OPENSSL_ROOT}-${OpenSSL_VERSION}/openssl-${OpenSSL_VERSION}.tar.gz"
        fi

		echo "Fetching OpenSSL source from ${OPENSSL_URL}"
		if ! fetchUrl "${OPENSSL_URL}" "${OPENSSL_TGZ}" ; then
			echo "    failed" >&2
			exit 1
		fi
	fi

	# versions/openssl_sha256 holds the hash of the version in versions/openssl;
	# change both together.
	verifySha256 "${OPENSSL_TGZ}" "${OpenSSL_SHA256}" || exit 1

	echo "Unpacking OpenSSL source"
	tar -xf "${OPENSSL_TGZ}"
fi



function buildOpenSSL {
	local PLATFORM=$1
	local ARCH=$2
	local SUBPLATFORM=$3

	# Boolean flag: if non-zero then configure CC/LD/CFLAGS/LDFLAGS etc.
	local CONFIGURE_CC_FOR_TARGET=1

	# Each target type in OpenSSL is given a name
	case "${PLATFORM}" in
		mac)
			if [ "${ARCH}" == "x86_64" -o "${ARCH}" == "ppc64" ] ; then
				SPEC="darwin64-${ARCH}-cc"
			else
				SPEC="darwin-${ARCH}-cc"
			fi
			;;
		linux)
			if [ "${ARCH}" == "x86_64" ] ; then
				SPEC="linux-x86_64"
			elif [[ "${ARCH}" =~ (x|i[3-6])86 ]] ; then
				SPEC="linux-x86"
			elif [ "${ARCH}" == "arm64" ] ; then
				SPEC="linux-aarch64"
			elif [[ "${ARCH}" =~ .*64 ]] ; then
				SPEC="linux-generic64"
			else
				SPEC="linux-generic32"
			fi
			;;
		android)
			configureAndroidToolchain "${ARCH}"
			export ANDROID_NDK_HOME="${ANDROID_TOOLCHAIN_BASE}"
			export PATH="${ANDROID_NDK_HOME}/bin:${PATH}"
			CONFIGURE_CC_FOR_TARGET=0

			if [ "${ARCH}" == "x86_64" ] ; then
				SPEC="android-x86_64"
			elif [[ "${ARCH}" =~ (x|i[3-6])86 ]] ; then
				# Work around a linker crash using the i686 gold linker in Android NDK r14
				export CFLAGS="-fuse-ld=bfd"
				SPEC="android-x86"
			elif [ "${ARCH}" == "arm64" ] ; then
				# Clang's integrated assembler is a bit broken so we need to force the use of GAS instead
				export CFLAGS="-fno-integrated-as"
				SPEC="android-arm64"
			elif [[ "${ARCH}" =~ armv(6|7) ]] ; then
				# Clang's integrated assembler is a bit broken so we need to force the use of GAS instead
				export CFLAGS="-fno-integrated-as"

				# When compiling with -mthumb, we need to link to libatomic
				EXTRA_OPTIONS="-latomic"

				SPEC="android-arm"
			elif [[ "${ARCH}" =~ .*64 ]] ; then
				SPEC="android64"
			else
				SPEC="android"
			fi
			;;
		ios)
			if [ "${ARCH}" == "x86_64" ] ; then
				SPEC="darwin64-x86_64-cc"
			else
				SPEC="iphoneos-cross"
			fi
			;;
	esac

	# Utility for displaying platform name
	if [ ! -z "${SUBPLATFORM}" ] ; then
		local NAME="${PLATFORM}/${ARCH}/${SUBPLATFORM}"
		local PLATFORM_NAME=${SUBPLATFORM}
	else
		local NAME="${PLATFORM}/${ARCH}"
		local PLATFORM_NAME=${PLATFORM}
	fi

	# The android-* targets derive the arch from the last portion of the target name
	# so this needs to be a prefix instead of suffix.
	CUSTOM_SPEC="livecode_${SPEC}"

	OPENSSL_ARCH_SRC="${OPENSSL_SRC}-${PLATFORM_NAME}-${ARCH}"

	# OpenSSL 3.0 dropped the `no-hw` and `no-rc5` Configure options (hw
	# engine support was deleted outright, and RC5 moved into the legacy
	# provider). Pass them only for 1.1.x builds.
	#
	# `no-module` (3.x only) compiles providers (default, legacy) as
	# builtins directly into libcrypto.a rather than as separate loadable
	# .so modules. Without this, the legacy provider lives in
	# ${prefix}/lib/ossl-modules/legacy.so — a path that only exists on
	# the build machine and isn't shipped with the engine. revsecurity
	# whole-archives libcrypto.a, so baking providers in means
	# OSSL_PROVIDER_load(NULL, "legacy") finds them at runtime without
	# needing any external module files.
	OPENSSL_LEGACY_DISABLE=""
	OPENSSL_3X_OPTS=""
	if [[ "${OpenSSL_VERSION}" == 1.* ]] ; then
		OPENSSL_LEGACY_DISABLE="no-rc5 no-hw"
	else
		OPENSSL_3X_OPTS="no-module"
	fi
	OPENSSL_ARCH_CONFIG="${OPENSSL_LEGACY_DISABLE} ${OPENSSL_3X_OPTS} no-threads shared -DOPENSSL_NO_ASYNC=1 --prefix=${INSTALL_DIR}/${NAME} ${CUSTOM_SPEC} ${EXTRA_OPTIONS}"

	# Copy the source to a target-specific directory
	if [ ! -d "${OPENSSL_ARCH_SRC}" ] ; then
		echo "Duplicating OpenSSL source directory for ${NAME}"
		cp -r "${OPENSSL_SRC}" "${OPENSSL_ARCH_SRC}"
	fi

	# Get the command used to build a previous copy, if any
	if [ -e "${OPENSSL_ARCH_SRC}/config.cmd" ] ; then
		OPENSSL_ARCH_CURRENT_CONFIG=`cat ${OPENSSL_ARCH_SRC}/config.cmd`
	else
		OPENSSL_ARCH_CURRENT_CONFIG=
	fi

	# Re-configure and re-build, if required
	if [ "${OPENSSL_ARCH_CONFIG}" != "${OPENSSL_ARCH_CURRENT_CONFIG}" ] ; then
		cd "${OPENSSL_ARCH_SRC}"

		# Customise the OpenSSL configuration to ensure variables are exported as functions
		cat > Configurations/99-livecode.conf << EOF
my %targets = (
"${CUSTOM_SPEC}" => {
	inherit_from => [ "${SPEC}" ],
	bn_ops => add("EXPORT_VAR_AS_FN"),
},
);
EOF

		if [ $CONFIGURE_CC_FOR_TARGET != 0 ] ; then
			setCCForTarget "${PLATFORM}" "${ARCH}" "${SUBPLATFORM}"
		fi

		echo "Configuring OpenSSL for ${NAME}"
		./Configure ${OPENSSL_ARCH_CONFIG}

		# iOS requires some tweaks to the source when building for devices
		if [ "${PLATFORM}" == "ios" -a "${ARCH}" != "i386 " ] ; then
			sed -i "" -e "s!static volatile sig_atomic_t intr_signal;!static volatile intr_signal;!" "crypto/ui/ui_openssl.c"
		fi

		# iOS SDKs don't work with makedepend
		if [ "${PLATFORM}" == "ios" ] ; then
			sed -i "" -e "s/MAKEDEPPROG=makedepend/MAKEDEPPROG=$\(CC\) -M/" Makefile
		fi

		echo "Building OpenSSL for ${NAME}"
		make clean && make depend && make ${MAKEFLAGS} && make install_sw
		RESULT=$?
		cd ..

		# Save the configuration for this build
		if [ $RESULT == 0 ] ; then
			echo "${OPENSSL_ARCH_CONFIG}" > "${OPENSSL_ARCH_SRC}/config.cmd"
		else
			echo "    failed"
			exit 1
		fi
	else
		echo "Found existing OpenSSL build for ${NAME}"
	fi

	if [ "${PLATFORM}" == "mac" -o "${PLATFORM}" == "ios" ] ; then
		CRYPTO_LIBS+="${INSTALL_DIR}/${NAME}/lib/libcrypto.a "
		SSL_LIBS+="${INSTALL_DIR}/${NAME}/lib/libssl.a "
	else
 		mkdir -p "${OUTPUT_DIR}/lib/${NAME}"
#        if [ ${OpenSSL_VERSION} == "1.1.1v" ] ; then
	    if [ -e "${INSTALL_DIR}/${NAME}/lib/libcrypto.a" ] ; then
   		    cp "${INSTALL_DIR}/${NAME}/lib/libcrypto.a" "${OUTPUT_DIR}/lib/${NAME}/libcustomcrypto.a"
    		cp "${INSTALL_DIR}/${NAME}/lib/libssl.a" "${OUTPUT_DIR}/lib/${NAME}/libcustomssl.a"
        else
		    cp "${INSTALL_DIR}/${NAME}/lib64/libcrypto.a" "${OUTPUT_DIR}/lib/${NAME}/libcustomcrypto.a"
		    cp "${INSTALL_DIR}/${NAME}/lib64/libssl.a" "${OUTPUT_DIR}/lib/${NAME}/libcustomssl.a"
        fi
	fi

	mkdir -p "${OUTPUT_DIR}/include"
#	cp -r "${INSTALL_DIR}/${NAME}/include/openssl" "${OUTPUT_DIR}/include/openssl"
	cp -r "${INSTALL_DIR}/${NAME}/include/openssl" "${OUTPUT_DIR}/include"
}


if [ "${ARCH}" == "universal" ] ; then
	# perform build for universal architectures
	for UARCH in ${UNIVERSAL_ARCHS} ; do
		buildOpenSSL "${PLATFORM}" "${UARCH}" "${SUBPLATFORM}"
	done

	# Create the universal libraries
	echo "Creating OpenSSL ${PLATFORM_NAME} universal libraries"
	mkdir -p "${OUTPUT_DIR}/lib/${PLATFORM}/${SUBPLATFORM}"
	lipo -create ${CRYPTO_LIBS} -output "${OUTPUT_DIR}/lib/${PLATFORM}/${SUBPLATFORM}/libcustomcrypto.a"
	lipo -create ${SSL_LIBS} -output "${OUTPUT_DIR}/lib/${PLATFORM}/${SUBPLATFORM}/libcustomssl.a"
	CRYPTO_LIBS=
	SSL_LIBS=
else
	buildOpenSSL "${PLATFORM}" "${ARCH}" "${SUBPLATFORM}"
fi
