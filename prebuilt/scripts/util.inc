# Common script functions

# Download url to file
function fetchUrl {
	URL=$1
	SAVEPATH=$2
	DOWNLOADED=0

	DOWNLOADED=0

	# Download using an HTTP client of some variety
	if which curl >/dev/null 2>&1 ; then
		curl --fail -L "${URL}" -o "${SAVEPATH}"
	elif which wget >/dev/null 2>&1 ; then
		wget "${URL}" -O "${SAVEPATH}"
	else
		# Perl as a last resort (useful for Cygwin)
		perl -MLWP::Simple -e "getstore('${URL}', '${SAVEPATH}') == 200 or exit 1"
	fi
	if [ $? == 0 ] ; then
		DOWNLOADED=1
		return 0
	fi
	# Leave no partial file behind, and report the failure to the caller.
	rm -f "${SAVEPATH}"
	return 1
}

# Check a downloaded file against its expected SHA-256 (from versions/<lib>_sha256).
# Removes the file and fails when it doesn't match, or when no hash was given.
function verifySha256 {
	local FILE=$1
	local EXPECTED=$2
	local ACTUAL

	if [ -z "${EXPECTED}" ] ; then
		echo "No SHA-256 for ${FILE}: add it to prebuilt/versions/ before building" >&2
		return 1
	fi
	if which sha256sum >/dev/null 2>&1 ; then
		ACTUAL=$(sha256sum "${FILE}" | cut -d ' ' -f 1)
	else
		ACTUAL=$(shasum -a 256 "${FILE}" | cut -d ' ' -f 1)
	fi
	if [ "${ACTUAL}" != "${EXPECTED}" ] ; then
		echo "SHA-256 mismatch for ${FILE}" >&2
		echo "  expected ${EXPECTED}" >&2
		echo "  got      ${ACTUAL}" >&2
		rm -f "${FILE}"
		return 1
	fi
	echo "SHA-256 of ${FILE} verified"
}

function fetchBinary
{
	cd "${BUILDDIR}"

	DOWNLOADED=0
	TARFILE="${ARCHIVE_DESTINATION}".tar

	#if directory $THIS does not exist then
	if [[ ! -d "$THIS"* ]] ; then
		# if $ARCHIVE_DESTINATION doesn't exist (file or directory) then
		if [ ! -f "$TARFILE" ] ; then
			echo "Fetching ${THIS} source"
			fetchUrl "${URL_ROOT}" "${TARFILE}"
			if [ $? != 0 ] ; then
				echo "downloading ${URL_ROOT} failed"
				# we no longer need $ARCHIVE_DESTINATION
				if [ -e "${ARCHIVE_DESTINATION}" ] ; then
					rm ${ARCHIVE_DESTINATION}
				fi
				exit
			fi
			DOWNLOADED=1
		fi # check for already downloaded source
	fi # check for existence of destination directory
}

function untarBinary
{
	if [ ${DOWNLOADED} == 1 ] ; then
		if [ -f "$TARFILE" ] ; then
			echo "Untarring ${TARFILE}"
			tar -xf "${TARFILE}"
		fi
	fi
}

function unzipBinary
{
	if [ ${DOWNLOADED} == 1 ] ; then
		if [ -f "$ARCHIVE_DESTINATION" ] ; then
			echo "Unzipping ${ARCHIVE_DESTINATION}.zip"
			unzip -o "${ARCHIVE_DESTINATION}.zip"
		fi
	fi
}

# special case: file is named ".tar" but needs to be unzipped
function unxzBinary
{
	if [ ${DOWNLOADED} == 1 ] ; then
		if [ -f "$ARCHIVE_DESTINATION" ] ; then
			echo "Unzipping ${ARCHIVE_DESTINATION}.tar"
			unzip "${ARCHIVE_DESTINATION}.tar"
		fi
	fi
}

# run make in the ${ARCHIVE_DESTINATION} directory
function makeBinary
{
	if [ ${DOWNLOADED} == 1 ] ; then
		if [ -e "${BUILDDIR}/${ARCHIVE_DESTINATION}/Makefile" ] ; then
			echo "running make"
			#mkdir -p ${BUILDDIR}/${ARCHIVE_DESTINATION}/build
			pushd "${BUILDDIR}/${ARCHIVE_DESTINATION}"
			make
			popd
		fi
	fi
}

# run cmake and make in the proper directories
function cmakeBinary
{
	if [ ${DOWNLOADED} == 1 ] ; then
		if [ -e "${BUILDDIR}/${ARCHIVE_DESTINATION}/CMakeLists.txt" ] ; then
			echo "running cmake"
			mkdir -p ${BUILDDIR}/${ARCHIVE_DESTINATION}/build
			pushd "${BUILDDIR}/${ARCHIVE_DESTINATION}"
			cmake -S . -B build ${CMAKEFLAGS}
			popd
			makeBinary
		fi
	fi
}

# run meson in the ${ARCHIVE_DESTINATION} directory
function mesonBinary
{
	if [ ${DOWNLOADED} == 1 ] ; then
		if [ -e "${BUILDDIR}/${ARCHIVE_DESTINATION}/meson.build" ] ; then
			echo "running meson and ninja"
			mkdir -p ${BUILDDIR}/${ARCHIVE_DESTINATION}/build
			pushd "${BUILDDIR}/${ARCHIVE_DESTINATION}"
			if [ -e "build/build.ninja" ] ; then
				meson setup --wipe build
			else
				meson setup build
			fi
			if [ -e "build/build.ninja" ] ; then
				echo "launching ninja"
				ninja -C build
			fi
			popd
		fi
	fi
}

# run cmake and make
# copy files if we have a newer version
function buildLibrary {
	if [ ${DOWNLOADED} == 1 ] ; then
		cmakeBinary
		mkdir -p ${FILE_DIRECTORY}
		cp ${BUILDDIR}/${ARCHIVE_DESTINATION}/*.h ${FILE_DIRECTORY}
		cp ${BUILDDIR}/${ARCHIVE_DESTINATION}/*.c ${FILE_DIRECTORY}
	fi
}

# run cmake
# run meson
# copy files if we have a newer version
function buildSrcLibrary {
	if [ ${DOWNLOADED} == 1 ] ; then
		cmakeBinary
		mesonBinary
		cp -r ${BUILDDIR}/${ARCHIVE_DESTINATION}/src/*.h ${INCLUDE_DIRECTORY}
		cp -r ${BUILDDIR}/${ARCHIVE_DESTINATION}/src/*.c ${FILE_DIRECTORY}
	fi
}
