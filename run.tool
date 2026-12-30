#!/bin/zsh
# iOS 26.7.5 on the iPhone 7 and 7 Plus (A10): iPhone9,1 (D10), iPhone9,3 (D101), iPhone9,2 (D11), iPhone9,4 (D111).
#
# Installs next to iOS 15.8.8 (a new "Xystem" volume; iOS 15 is turned off only once everything is on the iPhone and checked),
# then tether-boots the iPhone each time you run it again. Same boot chain as the iOS 18 port: checkm8 + the 15.8.8 LLB
# (iBootpatch2 -RF) + pongo with a 17.7 sepOS (sep_racer) + palera1n's KPF, ramdisk and binpack.
#
# Everything is built on this Mac from Apple's own files (downloaded once into deps/):
#  - iPadOS 26.7.5 for the iPad Pro A12X (23H250): root, SystemOS and AppOS images (about 9.5 GB), turned into this port's
#    images by artifacts/patchset/manifest.tsv (one line per change; applied with macOS's own bspatch)
#  - iOS 26.6.2 for the iPhone SE 2 (23G90): the iPhone-only files iPadOS lacks (7.3 GB, deleted once they are copied)
#  - iOS 15.8.8 for this iPhone: LLB, AOP firmware, and this model's own hardware files (about 5 GB, deleted once they are copied)
#  - iPadOS 17.7 (sepOS; the update ramdisk that splits the data volume) and iPadOS 18.7.13 (the kernel and video firmware for that ramdisk)
#    artifacts/patchset/files.tsv lists every file each model gets, where it comes from and its SHA-256
# Shipped pre-built: artifacts/kernelcache_intel.im4p (tvOS 26.6.1 AppleTV6,2 kernel + iPhone 7 drivers; the Qualcomm one is a patch on it), AVE.im4p (its video encoder
# firmware), devicetree/, split/ (what the data split boots), palera1n/ (palera1n's ramdisk, binpack and KPF with this port's
# fixes) and tools/ (sources in src/).
#
# Env: VERBOSE=1   verbose boot (kernel text instead of the Apple logo)
#      DEPS_FROM=<deps folder of the iPad Pro 2 iPadOS 26.7.5 port>   on a first run, copy its iPadOS 26.7.5 images instead of downloading them
#
# Runs on macOS 12 or newer (Intel needs nothing else; Apple Silicon needs Rosetta for palera1n's tools).

set -eo pipefail

cd "${0:A:h}"
P="$PWD"

artifacts_path="$P/artifacts"
deps_path="$P/deps"
boot_base="$P/boot"

ipsw_15_7='https://updates.cdn-apple.com/2025FallFCS/fullrestores/122-77496/774C7319-F63C-4C05-9C6C-49F5F0966540/iPhone_4.7_P3_15.8.8_19H422_Restore.ipsw'
ipsw_15_7p='https://updates.cdn-apple.com/2025FallFCS/fullrestores/122-77525/29E86E57-1478-4ABD-BF2F-3CA41EF1CB7E/iPhone_5.5_P3_15.8.8_19H422_Restore.ipsw'
ipsw_17='https://updates.cdn-apple.com/2024FallFCS/fullrestores/062-78914/A081E8C4-D00A-4FC5-A650-A42EA1726236/iPad_10.2_17.7_21H16_Restore.ipsw'
ipsw_17_ipp2='https://updates.cdn-apple.com/2024FallFCS/fullrestores/062-79162/2BF98484-9B71-4DCA-9957-68C168DBF85D/iPad_Pro_HFR_17.7_21H16_Restore.ipsw'
ipsw_18='https://updates.cdn-apple.com/2026WinterFCS/34ac9be4-8e8a-450f-800f-2a4d51a2deb4/iPad_10.2_18.7.13_22H401_Restore.ipsw'
ipsw_26='https://updates.cdn-apple.com/2026FallFCS/f7289698-48a9-446b-83a1-0d6ee623307d/iPad_Pro_A12X_26.7.5_23H250_Restore.ipsw'
ipsw_se2='https://updates.cdn-apple.com/2026SummerFCS/bde08c8a-2ce6-444f-9d92-13962ab7eacc/iPhone12,8_26.6.2_23G90_Restore.ipsw'
required_build=19H422                  # iOS 15.8.8, the iPhone's own system
spoof=j171ap                           # the iPad 7 (same chip): its ticket name and sepOS

# Apple's images and the AEA keys of the encrypted ones: what Apple's key service returns for each file's header
# (ipsw fw aea --key). aeadec checks every MAC and segment hash, so a damaged download fails.
img_root=141-99662-028.dmg             # iPadOS 26.7.5 (23H250)
img_os=141-99664-028.dmg
img_app=141-88242-029.dmg
img_se2=094-95662-090.dmg              # iPhone SE 2, iOS 26.6.2 (23G90)
typeset -A aea_key=(
	$img_root 153fab85da2a24950ea4c8a29e775a29a34d5a1f88f618a3ab1561f978c9ab2b
	$img_os   3cf330a28fec92e582e88006cd9817f182bd301c9839b7c08c326f07f0004dc1
	$img_se2  0cc97b07b5fa10233e39fabe433a35b4fd243007bcae08d7f167634d7caa7cc9
)

boot_args='wdt=-1 wlan.factory=1'
[[ -n "$VERBOSE" ]] && boot_args="-v $boot_args"
p1_flags=0x81                          # rootful (0x1) | ssv (0x80): the KPF fakefs-root redirect needs both; auto-detect misses Darwin 25
[[ -n "$VERBOSE" ]] && p1_flags=$(printf "%#x" $(( p1_flags | 0x4000000 )))   # verbose_boot: no palera1n splash over the text

# disk images of this script that are still mounted (an earlier run was stopped)
function detach_images
{
	local m real="${P:A}"
	mount | sed -n 's|^/dev/[^ ]* on \(/.*\) (.*|\1|p' | while IFS= read -r m
	do
		[[ "$m" != "$P/"* && "$m" != "$real/"* ]] || hdiutil detach "$m" -force -quiet < /dev/null 2> /dev/null || true
	done
}
detach_images

rm -rf "${P:?}/temp"
mkdir -p "$P/temp"
pushd "$P/temp" > /dev/null

# EXIT traps set inside a function run when that function returns (zsh), and local_traps then brings back this one
setopt local_traps
zmodload -F zsh/files b:zf_ln
iproxy_pid=
cleaned=
unfinished=                            # file that is there from the first change on the iPhone until everything is verified: "ios15" while iOS 15 can still start
function stop_iproxy { [[ -n "$iproxy_pid" ]] && { kill $iproxy_pid 2> /dev/null || true }; iproxy_pid=; true }   # only the one this script started
function at_exit
{
	[[ -z "$cleaned" ]] || return 0
	cleaned=1
	stop_iproxy
	detach_images
	[[ -n "$unfinished" && -e "$unfinished" ]] || return 0
	if [[ "$(<"$unfinished")" == ios15 ]]
	then
		user_message 'NOT FINISHED: iOS 26 is not complete. iOS 15 is still on the iPhone and starts as before (hold volume down + power to restart)'
	else
		user_message 'NOT FINISHED: iOS 26 is not complete, so the iPhone cannot start yet. Your apps and photos were not touched'
	fi
	user_message 'to go on, put the iPhone in DFU and install again. To go back instead, restore iOS 15.8.8 (this erases the iPhone)'
}
trap at_exit EXIT
# a command that fails inside a function ends zsh without the EXIT trap
function on_error { local rc=$?; (( ZSH_SUBSHELL )) || at_exit; exit $rc }
trap on_error ZERR
trap 'exit 130' INT

# MARK: utilities

function user_message
{
	echo "\e[35m$1\e[0m" >&2
}

function user_prompt_enter
{
	echo -n "\e[35m($1) \e[0m"
	read
}

function user_prompt_yes_no
{
	echo -n "\e[35m($1 y/n) \e[0m"
	read answer
	[[ "${(L)answer}" == (y|yes) ]]
}

function user_countdown
{
	for count in {$1..1}
	do
		user_message "$count..."
		sleep 1
	done
}

# a device sitting in Recovery mode (auto-boot=false after a keybagd/panic reboot, or a failed boot): set auto-boot=true
# from iBoot so the next boot doesn't fall back into recovery. Touches nothing else in nvram.
function recovery_autoboot_fix
{
	[[ "$(irecovery -q 2> /dev/null)" == *'MODE: Recovery'* ]] || return 1
	user_message 'device is in Recovery mode: setting auto-boot=true (setenv + saveenv)'
	irec -c 'setenv auto-boot true' || return 1
	irec -c 'saveenv' || return 1
	user_message 'auto-boot=true saved'
	return 0
}

function user_dfu_helper
{
	recovery_autoboot_fix || true
	while [[ "$(irecovery -q 2> /dev/null)" != *'MODE: DFU'* ]]
	do
		user_prompt_enter 'no dfu device found, enter for instructions'

		user_message 'get ready'
		user_countdown 3

		user_message 'hold \e[4mvolume down\e[24m + \e[4mpower\e[24m'
		user_countdown 10

		user_message 'release \e[4mpower\e[24m, keep holding \e[4mvolume down\e[24m'
		user_countdown 10
	done
}

function get_dfu_ecid
{
	irecovery -q | grep '^ECID:' | cut -d x -f 2 | sed 's/^0*//;y/abcdef/ABCDEF/'
}

# model from the DFU device: sets $model, $board, $size (7 / 7p), $modem
function check_model
{
	model="$(irecovery -q | grep '^MODEL:' | awk '{print $2}')"
	case "$model" in
		d10ap)  size=7;  modem=qualcomm; model_string='iPhone 7 (Qualcomm modem)' ;;
		d101ap) size=7;  modem=intel;    model_string='iPhone 7 (Intel modem)' ;;
		d11ap)  size=7p; modem=qualcomm; model_string='iPhone 7 Plus (Qualcomm modem)' ;;
		d111ap) size=7p; modem=intel;    model_string='iPhone 7 Plus (Intel modem)' ;;
		*) user_message "this script supports the iPhone 7 / 7 Plus (d10/d101/d11/d111) only; found '$model'"; exit 1 ;;
	esac
	board="${model%ap}"
	llb_family="${model:0:3}"            # d10 / d11 (one LLB per size)
	ipsw_15="$ipsw_15_7"; [[ $size == 7 ]] || ipsw_15="$ipsw_15_7p"
}

# wait until a DFU/Recovery device answers irecovery (USB re-enumerates slowly on newer macOS)
function wait_irecovery
{
	local i
	for i in {1..60}
	do
		irecovery -q > /dev/null 2>&1 && return 0
		sleep 0.25
	done
	return 1
}

# irecovery send/command, retried while the device re-enumerates
function irec
{
	local i
	for i in {1..8}
	do
		wait_irecovery || true
		irecovery "$@" > /dev/null 2>&1 && return 0
		sleep 0.5
	done
	user_message "irecovery $* failed"
	return 1
}

# sshrd.sh's boot sequence for CPID 0x8010 (iBSS, iBEC, go, then the ramdisk files), with each step waiting for
# the device instead of fixed sleeps
function boot_sshrd_images
{
	local R="$PWD/sshramdisk"
	user_message 'pwning and booting the SSH ramdisk'
	gaster pwn > /dev/null
	gaster reset > /dev/null 2>&1 || true

	irec -f "$R/iBSS.img4"
	sleep 2
	irec -f "$R/iBEC.img4"
	irec -c go
	sleep 3

	irec -f "$R/logo.img4"
	irec -c 'setpicture 0x1'
	irec -f "$R/ramdisk.img4"
	irec -c ramdisk
	irec -f "$R/devicetree.img4"
	irec -c devicetree
	irec -f "$R/trustcache.img4"
	irec -c firmware
	irec -f "$R/kernelcache.img4"
	irec -c bootx
}

function boot_ssh_ramdisk
{
	user_dfu_helper
	pushd SSHRD_Script > /dev/null
	./sshrd.sh 15.8.8                      # (this version's ramdisk build needs no admin password)
	boot_sshrd_images
	popd > /dev/null

	sleep 15

	stop_iproxy
	if lsof -nP -iTCP:2222 -sTCP:LISTEN > /dev/null 2>&1
	then
		user_message 'port 2222 is in use on this Mac (another iproxy or SSH tunnel?): close it and run the script again'
		exit 1
	fi
	iproxy 2222 22 > /dev/null &
	iproxy_pid=$!

	sleep 5
}

function ios_ssh
{
	for retry in {1..5}
	do
		sshpass -p alpine ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -p 2222 root@localhost "$@" && return

		user_message "ssh command failed ($*), retrying"
		sleep 5
	done

	user_message 'giving up'
	exit 1
}

function ios_ssh_try
{
	sshpass -p alpine ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -p 2222 root@localhost "$@"
}

function ios_scp_to
{
	local extra_args=()
	[[ "$(scp 2>&1)" == *O* ]] && extra_args=(-O)

	for retry in {1..5}
	do
		sshpass -p alpine scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -P 2222 $extra_args "$1" "root@localhost:$2" && return

		user_message "scp command failed ($1 -> $2), retrying"
		sleep 5
	done

	user_message 'giving up'
	exit 1
}

# one member of a remote zip (IPSW) over HTTP ranges, with SSHRD_Script's pzb: <url> <member path> <out file>
function zip_get
{
	local d="${deps_path:?}/.zip_get"
	user_message "fetching ${2:t}"
	rm -rf "${d:?}"; mkdir -p "$d"
	( cd "$d" && "$deps_path/SSHRD_Script/Darwin/pzb" -g "$2" "$1" ) || true
	[[ -s "$d/${2:t}" ]] || { user_message "failed to fetch $2"; exit 1 }
	mv "$d/${2:t}" "$3"
	rm -rf "${d:?}"
}

function free_gb
{
	echo $(( $(df -k "$1" | awk 'NR == 2 { print $4 }') / 1024 / 1024 ))
}

# MARK: dependencies

# palera1n's ramdisk.dmg, binpack.dmg and checkra1n-kpf-pongo are NOT downloaded: this port's versions are in artifacts/palera1n
function check_and_get_deps
{
	if [[ $(arch) == arm64 ]] && ! arch -x86_64 true 2> /dev/null
	then
		user_message 'please install rosetta and re-run the script'
		open -b com.apple.OAHSoftwareUpdateApp
		exit 1
	fi

	# stock macOS only; everything else comes from artifacts/ or deps/
	for tool in curl unzip codesign hdiutil diskutil df shasum bspatch dd tar lsof xxd openssl plutil ditto newfs_hfs
	do
		command -v $tool > /dev/null || { user_message "missing $tool"; exit 1 }
	done

	[[ -s "$artifacts_path/SHA256SUMS" ]] || { user_message 'artifacts/ is missing or incomplete'; exit 1 }
	( cd "$artifacts_path" && shasum -a 256 -c --quiet SHA256SUMS ) || { user_message 'artifacts/ does not match artifacts/SHA256SUMS (damaged or incomplete copy of this folder)'; exit 1 }
	xattr -cr "$artifacts_path/tools"
	chmod +x "$artifacts_path/tools/"*

	# our tools first, so the user's own irecovery/gaster/iproxy/sshpass/img4/palera1n/pzb are never picked
	path=("$artifacts_path/tools" "$deps_path/SSHRD_Script/Darwin" "$deps_path" $path)

	if [[ ! -e "$deps_path/.complete" ]]
	then
		user_prompt_enter 'missing shared dependencies, enter to fetch them'

		mkdir -p "$deps_path"
		pushd "$deps_path" > /dev/null
		rm -rf ./SSHRD_Script ./SSHRD_Script-*(N) ./sshtars-*(N)      # left by a download that stopped

		user_message 'fetching shared dependencies'

		curl -Lf 'https://github.com/verygenericname/SSHRD_Script/archive/d99ec4a19172b87d80fd9dea25eabf39291425a0.zip' | tar xf -
		mv SSHRD_Script-* SSHRD_Script
		curl -Lf 'https://github.com/verygenericname/sshtars/archive/9f9551a14a268148d920370635e9c1bce33bf49c.zip' | tar xf -
		mv sshtars-*/* SSHRD_Script/sshtars
		rmdir ./sshtars-*

		curl -LfO 'https://github.com/asdfugil/ipad6-ipados18/releases/download/2025.11.17/Pongo.bin'
		curl -LfO 'https://sep.lol/files/releases/v1.0.4/046aaa68a518c270f3050363c4ce6e0eab0129797a8a0b711f1e9f526266970c47eb4b482298d620e9b8d6546f764fd3/sep_racer'
		curl -LfO 'https://github.com/palera1n/palera1n/releases/download/v2.4/palera1n-macos-universal'
		chmod +x palera1n-macos-universal

		touch .complete
		popd > /dev/null
	fi

	cp "$artifacts_path/tools/gaster" "$deps_path/SSHRD_Script/Darwin/gaster"
	chmod +x "$deps_path/SSHRD_Script/Darwin/"*

	cp -R "$deps_path/SSHRD_Script" .
	chmod -R +x SSHRD_Script
	cp "$deps_path/Pongo.bin" "$deps_path/sep_racer" .
	cp "$artifacts_path/palera1n/ramdisk.dmg" "$artifacts_path/palera1n/binpack.dmg" "$artifacts_path/palera1n/checkra1n-kpf-pongo" .

	path=("$artifacts_path/tools" "$PWD/SSHRD_Script/Darwin" "$deps_path" ${path:#$deps_path/SSHRD_Script/Darwin})

	for tool in img4 img4tool iBoot64Patcher irecovery iproxy sshpass pzb
	do
		[[ "$(command -v $tool)" == "$PWD/SSHRD_Script/Darwin/$tool" ]] || { user_message "missing $tool in SSHRD_Script"; exit 1 }
	done
}

# small pieces of Apple's firmware over HTTP ranges; needs $model
function get_model_deps
{
	[[ -s "$deps_path/LLB.$llb_family.im4p"          ]] || zip_get "$ipsw_15" "Firmware/all_flash/LLB.$llb_family.RELEASE.im4p" "$deps_path/LLB.$llb_family.im4p"
	[[ -s "$deps_path/AOP.im4p"                      ]] || zip_get "$ipsw_15" Firmware/AOP/aopfw-t8010aop.im4p "$deps_path/AOP.im4p"
	[[ -s "$deps_path/sep-firmware.$spoof.im4p"      ]] || zip_get "$ipsw_17" Firmware/all_flash/sep-firmware.j171.RELEASE.im4p "$deps_path/sep-firmware.$spoof.im4p"
	[[ -s "$deps_path/custom_sep.im4p"               ]] || build_sep
}

# only for an iPhone whose data volume iOS 17, 18 or 26 has never used
function get_split_deps
{
	[[ -s "$deps_path/AVE18.im4p" ]] || zip_get "$ipsw_18" Firmware/ave/AppleAVE2FW_H9.im4p "$deps_path/AVE18.im4p"
	[[ -s "$deps_path/rd17.dmg" ]] || build_rd17
}

# what the install puts on the iPhone for that split boot
function get_split_kernel
{
	[[ -s "$deps_path/kernelcache18.$spoof.im4p" ]] || zip_get "$ipsw_18" kernelcache.release.ipad7c "$deps_path/kernelcache18.$spoof.im4p"
}

# <Apple's mounted image> <list of paths> <out>: copies those files out of it
function copy_listed
{
	tar --no-mac-metadata --no-xattrs --no-fflags -cf - -C "$1" -T "$2" | { tar -xf - -C "$3" && cat > /dev/null }      # (cat: tar stops reading at the end mark, before the last padding)
	[[ "$(cd "$3" && find . -type f | wc -l | tr -d ' ')" == "$(wc -l < "$2" | tr -d ' ')" ]] || { user_message "not every file of ${2:t} was copied"; exit 1 }
}

# install-only inputs (booting an installed iPhone needs none of these)
function check_install_deps
{
	local f gb d26="${deps_path:?}/26images_23H250" se2="${deps_path:?}/se2files" fl="$artifacts_path/patchset/files.tsv"

	# iPhone-only files from the iPhone SE 2's root image (downloaded, mounted read-only, deleted after)
	if [[ ! -e "$se2/.complete" ]]
	then
		gb=$(free_gb "$P")
		(( gb >= 18 )) || { user_message "the iPhone SE 2 image needs about 18 GB free on this Mac for a while; only $gb GB free"; exit 1 }
		user_prompt_enter 'missing the iPhone files of iOS 26.6.2 (7.3 GB download, 520 MB are kept), enter to fetch them'
		rm -rf "${se2:?}"
		mkdir -p "$se2/files" "$se2/mnt"
		zip_get "$ipsw_se2" $img_se2.aea "$se2/$img_se2.aea"
		user_message "decrypting $img_se2"
		aeadec "$se2/$img_se2.aea" "$se2/$img_se2" "${aea_key[$img_se2]}" || { user_message "failed to decrypt $img_se2.aea"; exit 1 }
		rm "${se2:?}/${img_se2:?}.aea"
		hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$se2/mnt" "$se2/$img_se2" > /dev/null 2>&1 || { user_message 'failed to mount the iPhone SE 2 image'; exit 1 }
		trap "hdiutil detach '$se2/mnt' -quiet 2> /dev/null" EXIT
		awk -F'\t' '$5 == "se2" { print $6 }' "$fl" | LC_ALL=C sort -u > "$se2/list.txt"
		user_message "copying $(wc -l < "$se2/list.txt" | tr -d ' ') iPhone files"
		copy_listed "$se2/mnt" "$se2/list.txt" "$se2/files"
		hdiutil detach "$se2/mnt" -quiet
		trap - EXIT
		rmdir "${se2:?}/mnt"
		rm "${se2:?}/${img_se2:?}" "${se2:?}/list.txt"
		touch "$se2/.complete"
	fi

	if [[ ! -e "$d26/.complete" && -n "$DEPS_FROM" ]]
	then
		[[ -e "$DEPS_FROM/26images_23H250/.complete" ]] || { user_message "DEPS_FROM has no complete iPadOS 26.7.5 images: $DEPS_FROM"; exit 1 }
		user_message "copying the iPadOS 26.7.5 images from $DEPS_FROM"
		rm -rf "${d26:?}"
		cp -Rc "$DEPS_FROM/26images_23H250" "$d26" 2> /dev/null || cp -R "$DEPS_FROM/26images_23H250" "$d26"
	fi

	# Apple's iPadOS 26.7.5 images (iPad Pro A12X IPSW): root + SystemOS are AEA-encrypted, AppOS is not
	if [[ ! -e "$d26/.complete" ]]
	then
		# peak use is about 17 GB (each .aea is deleted once decrypted; 14 GB stays), plus 8 GB for building the images later
		gb=$(free_gb "$P")
		(( gb >= 26 )) || { user_message "the iPadOS 26 images need about 26 GB free on this Mac; only $gb GB free"; exit 1 }
		user_prompt_enter 'missing the iPadOS 26.7.5 images (9.5 GB download, 14 GB on disk), enter to fetch them'
		rm -rf "${d26:?}"
		mkdir -p "$d26"
		for f in $img_root $img_os
		do
			zip_get "$ipsw_26" $f.aea "$d26/$f.aea"
			user_message "decrypting $f"
			aeadec "$d26/$f.aea" "$d26/$f" "${aea_key[$f]}" || { user_message "failed to decrypt $f.aea"; exit 1 }
			rm "${d26:?}/${f:?}.aea"
		done
		zip_get "$ipsw_26" $img_app "$d26/$img_app"
		touch "$d26/.complete"
	fi
}

# this model's hardware files from its iOS 15.8.8 root image (downloaded, mounted read-only, deleted after); needs $model
function get_15_files
{
	local d15="${deps_path:?}/15files/${size:?}" root15=098-68844-067.dmg gb a b
	[[ -e "$d15/.complete" ]] && return 0
	[[ $size == 7 ]] || root15=098-68728-067.dmg
	gb=$(free_gb "$P")
	(( gb >= 8 )) || { user_message "the iOS 15 root image needs about 8 GB free; only $gb GB free"; exit 1 }
	user_message 'fetching the iOS 15.8.8 root image of this model (about 5 GB, deleted once the needed files are copied). The iPhone can stay in DFU'
	rm -rf "${d15:?}"
	mkdir -p "$d15/files" "$d15/mnt"
	zip_get "$ipsw_15" $root15 "$d15/$root15"
	hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$d15/mnt" "$d15/$root15" > /dev/null 2>&1 || { user_message 'failed to mount the iOS 15 root image'; exit 1 }
	trap "hdiutil detach '$d15/mnt' -quiet 2> /dev/null" EXIT
	a=d10 b=d101; [[ $size == 7 ]] || a=d11 b=d111      # both models of this size
	awk -F'\t' -v a=$a -v b=$b '$5 == "15" && index("," $1 ",", "," a ",") + index("," $1 ",", "," b ",") { print $6 }' "$artifacts_path/patchset/files.tsv" | LC_ALL=C sort -u > "$d15/list.txt"
	copy_listed "$d15/mnt" "$d15/list.txt" "$d15/files"
	hdiutil detach "$d15/mnt" -quiet
	trap - EXIT
	rmdir "${d15:?}/mnt"
	rm "${d15:?}/${root15:?}" "${d15:?}/list.txt"
	touch "$d15/.complete"
}

# MARK: install-time Mac-side prep

# deps/custom_sep.im4p: the iPad Pro 2 (T8011) 17.7 sepOS patched to run on the iPhone 7 (T8010), encrypted again with the iPad 7
# sepOS key and put into the iPad 7's im4p. With the plain iPad 7 one the home button and Touch ID don't work.
function build_sep
{
	local src="$deps_path/sep-firmware.j121.im4p" dst="$deps_path/sep-firmware.$spoof.im4p" z
	local src_key=c792fd7b31e778485c0c1f3018e1858c72dec944f478740c6fbb96b292e344b2d391a28d49e42d0d1782858f5daa679b
	local iv=18270b0179e61e4925531cb0c7ca6b1b key=072f0aee07c03a5d6f91221895be4050ec584c7d7dc593af90f16d4cfa2d5b32
	[[ -s "$src" ]] || zip_get "$ipsw_17_ipp2" Firmware/all_flash/sep-firmware.j121.RELEASE.im4p "$src"
	user_message 'building the sepOS'
	mkdir -p sep_work
	function sep_put { [[ "$(xxd -s $2 -l $(( ${#3} / 2 )) -p "$1")" == "$3" ]] || { user_message "sepOS: unexpected bytes at $2"; exit 1 }; echo -n "$4" | xxd -r -p | dd conv=notrunc bs=1 seek=$2 of="$1" 2> /dev/null }
	img4 -i "$src" -o sep_work/dec.bin -k $src_key > /dev/null
	dd if=sep_work/dec.bin bs=65536 skip=1 of=sep_work/lzvn.bin 2> /dev/null
	lzvn -d sep_work/lzvn.bin sep_work/sep.bin > /dev/null 2>&1
	sep_put sep_work/sep.bin 645980 11 10                    # chip id: movw r0,#0x8011 -> #0x8010
	sep_put sep_work/sep.bin 2568292 "$(xxd -s 2568292 -l 4 -p sep_work/sep.bin)" 00bf00bf      # CRC32 check branch -> nop nop
	lzvn -e sep_work/sep.bin sep_work/lzvn2.bin > /dev/null 2>&1
	dd conv=notrunc bs=65536 seek=1 if=sep_work/lzvn2.bin of=sep_work/dec.bin 2> /dev/null
	sep_put sep_work/dec.bin 5612 "$(xxd -s 5612 -l 4 -p sep_work/dec.bin)" 00f020e3           # boot stub: checksum after unpacking -> nop
	z=$(stat -f %z sep_work/lzvn2.bin)
	sep_put sep_work/dec.bin 16 "$(xxd -s 16 -l 4 -p sep_work/dec.bin)" "$(printf '%02x%02x%02x%02x' $(( z & 255 )) $(( z >> 8 & 255 )) $(( z >> 16 & 255 )) $(( z >> 24 & 255 )))"
	# the key must open the plain im4p, or the SEP would decrypt this one to noise
	img4 -i "$dst" -o sep_work/chk.bin -k "$iv$key" > /dev/null
	LC_ALL=C grep -qa 'Built by' sep_work/chk.bin || { user_message 'the sepOS key does not fit'; exit 1 }
	openssl enc -aes-256-cbc -iv $iv -K $key -in sep_work/dec.bin -out sep_work/enc.bin
	img4 -i "$dst" -R sep_work/enc.bin -o sep_work/custom_sep.im4p > /dev/null
	[[ "$(shasum -a 256 sep_work/custom_sep.im4p | cut -c1-64)" == d6a85228074ca32858d9429f289b5922dd5cacd90b9c014f4f35a12e8d186f10 ]] || { user_message 'the sepOS is not as expected'; exit 1 }
	mv sep_work/custom_sep.im4p "$deps_path/custom_sep.im4p"
}

# deps/rd17.dmg: Apple's iPadOS 17.7 update ramdisk with artifacts/split/rd17payload (source: src/rd17), which runs Apple's own
# apfs_migrator to split the data volume into Data + User. HFS+ because the KPF writes the ramdisk's size into its first bytes.
function build_rd17
{
	local w="$PWD/rd17_work" hd='hdiutil attach -nobrowse -imagekey diskimage-class=CRawDiskImage' dev f used ld
	zip_get "$ipsw_17" 044-17392-018.dmg "$PWD/ramdisk17.im4p"
	user_message 'building the ramdisk for the data split'
	mkdir -p "$w/mnt" "$w/stage"
	trap "hdiutil detach '$w/mnt' -force -quiet 2> /dev/null" EXIT
	img4 -i ramdisk17.im4p -o "$w/apple.dmg" > /dev/null
	${=hd} -readonly -owners on -mountpoint "$w/mnt" "$w/apple.dmg" > /dev/null 2>&1
	tar --no-mac-metadata --no-xattrs --no-acls -cf "$w/rd.tar" -C "$w/mnt" --exclude ./usr/standalone/firmware --exclude ./usr/lib/updaters \
		--exclude ./usr/local/bin/restored_update --exclude ./private/etc/master.passwd --exclude ./.fseventsd .
	hdiutil detach "$w/mnt" -quiet
	${=hd} -readonly -mountpoint "$w/mnt" "$w/apple.dmg" > /dev/null 2>&1      # (owners off: this file is root's only)
	cp "$w/mnt/private/etc/master.passwd" "$w/master.passwd"
	hdiutil detach "$w/mnt" -quiet

	tar -xf "$w/rd.tar" -C "$w/stage"
	cp "$artifacts_path/split/rd17payload" "$w/stage/usr/local/bin/rd17payload"; chmod 755 "$w/stage/usr/local/bin/rd17payload"
	ld="$w/stage/System/Library/LaunchDaemons"
	plutil -replace ProgramArguments -json '["/usr/local/bin/rd17payload", "noop"]' "$ld/com.apple.restored_update.plist"
	cat > "$ld/com.apple.rd17.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>com.apple.rd17</string>
	<key>ProgramArguments</key><array><string>/usr/local/bin/rd17payload</string></array>
	<key>RunAtLoad</key><false/>
	<key>StartInterval</key><integer>30</integer>
	<key>POSIXSpawnType</key><string>Interactive</string>
	<key>EnablePressuredExit</key><false/>
	<key>StandardOutPath</key><string>/dev/console</string>
	<key>StandardErrorPath</key><string>/dev/console</string>
	<key>Umask</key><integer>0</integer>
</dict>
</plist>
PL
	chmod 644 "$ld/com.apple.rd17.plist"
	cp "$w/master.passwd" "$w/stage/private/etc/master.passwd"; chmod 600 "$w/stage/private/etc/master.passwd"
	mkdir -p "$w/stage/cores/usr/lib"
	ln -s /sbin/launchd "$w/stage/cores/ploosh"
	ln -s /usr/lib/dyld "$w/stage/cores/usr/lib/dyld"
	ln -s seputil "$w/stage/usr/libexec/init_data_protection"
	ln -s /mnt7 "$w/stage/private/xarts"

	# a roomy image first to see how much it needs, then the real one
	local mb
	for mb in 260 0
	do
		(( mb )) || mb=$(( used / 1024 * 110 / 100 + 12 ))
		rm -f "${w:?}/rd.dmg"
		dd if=/dev/zero of="$w/rd.dmg" bs=1m count=$mb 2> /dev/null
		dev=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage "$w/rd.dmg" 2> /dev/null | awk 'NR == 1 { print $1 }')
		[[ $dev == /dev/disk* ]] || { user_message 'could not attach the new ramdisk'; exit 1 }
		newfs_hfs -s -v rd17 "${dev/disk/rdisk}" > /dev/null
		hdiutil detach $dev -quiet
		${=hd} -mountpoint "$w/mnt" "$w/rd.dmg" > /dev/null 2>&1
		ditto --hfsCompression --noextattr --noqtn --noacl "$w/stage" "$w/mnt"
		used=$(df -k "$w/mnt" | awk 'NR == 2 { print $3 }')
		sync
		hdiutil detach "$w/mnt" -quiet
	done
	[[ "$(xxd -l 4 -p "$w/rd.dmg")" == 00000000 ]] || { user_message 'the ramdisk has data in its boot block'; exit 1 }

	# everything belongs to root, as on Apple's
	( cd "$w/stage" && find . -mindepth 1 | sed 's|^\./||' ) | while IFS= read -r f
	do
		hfsplus "$w/rd.dmg" chown 0:0 "$f" > /dev/null 2>&1 < /dev/null || { user_message "ramdisk: chown failed for $f"; exit 1 }
	done
	hfsplus "$w/rd.dmg" chown 0:80 var > /dev/null 2>&1 || true
	${=hd} -readonly -owners on -mountpoint "$w/mnt" "$w/rd.dmg" > /dev/null 2>&1
	for f in sbin/launchd usr/lib/dyld usr/local/bin/rd17payload System/Library/LaunchDaemons/com.apple.rd17.plist System/Library/Filesystems/apfs.fs/apfs_migrator \
		System/Library/LaunchDaemons/com.apple.restored_update.plist sbin/mount_apfs sbin/mount_tmpfs sbin/umount
	do
		[[ "$(stat -L -f %u "$w/mnt/$f")" == 0 ]] || { user_message "ramdisk: $f is missing or not root's"; exit 1 }
	done
	[[ -z "$(find "$w/mnt" -mindepth 1 ! -type l ! -user 0 2> /dev/null | grep -vE '/\.(fseventsd|Trashes|HFS\+ Private|journal)' | head -1)" ]] || { user_message 'ramdisk: some files are not root'"'"'s'; exit 1 }
	cmp -s "$artifacts_path/split/rd17payload" "$w/mnt/usr/local/bin/rd17payload" || { user_message 'ramdisk: the tool in it is damaged'; exit 1 }
	hdiutil detach "$w/mnt" -quiet
	trap - EXIT
	mv "$w/rd.dmg" "$deps_path/rd17.dmg"
	rm -rf "${w:?}" ./ramdisk17.im4p
}

# This port's root.dmg, os.dmg and app.dmg from Apple's images + artifacts/patchset (manifest.tsv: one line per change).
# Each image is an APFS clone of Apple's, grown, mounted without owners (the only writable mount without admin rights), and
# every changed file is rewritten in place (Apple's inode, owner, flags and hard links stay) with bspatch. Files created here
# belong to this Mac's user; do_install gives them to root on the iPhone. Every changed file is then checked against its SHA-256.
function build_images
{
	local ps="$artifacts_path/patchset" vol img mp v op p mode ow a o pl f n size dev
	local gb=$(free_gb "$P")
	(( gb >= 11 )) || { user_message "building the images needs about 11 GB free on this Mac; only $gb GB free. The iPhone has not been modified"; exit 1 }
	typeset -A src=(root $img_root os $img_os app $img_app) grow=(root 2147483648 os 1073741824 app 67108864)
	for vol in root os app
	do
		user_message "building $vol.dmg"
		img=$vol.dmg mp="$PWD/mnt_$vol"
		rm -f $img
		cp -c "$deps_path/26images_23H250/$src[$vol]" $img
		size=$(( $(stat -f %z $img) + grow[$vol] ))
		dd if=/dev/null of=$img bs=1 seek=$size 2> /dev/null
		[[ $(stat -f %z $img) == $size ]] || { user_message "could not grow $vol.dmg"; exit 1 }
		dev=$(hdiutil attach -nomount -noverify $img 2> /dev/null | awk 'NR == 1 { print $1 }')
		[[ $dev == /dev/disk* ]] || { user_message "could not attach $vol.dmg"; exit 1 }
		diskutil apfs resizeContainer $dev 0 > /dev/null || { hdiutil detach $dev -quiet; user_message "could not resize $vol.dmg"; exit 1 }
		hdiutil detach $dev -quiet
		mkdir -p "$mp"
		hdiutil attach -nobrowse -noverify -owners off -mountpoint "$mp" $img > /dev/null 2>&1 || { user_message "could not mount $vol.dmg"; exit 1 }
		trap "hdiutil detach '$mp' -force -quiet 2> /dev/null" EXIT
		rm -f check_$vol.txt; n=0
		while IFS=$'\t' read -r v op p mode ow a o pl
		do
			[[ $v == $vol ]] || continue
			f="$mp$p"
			case $op in
			(P)	[[ -f "$f" && ! -L "$f" ]] || { user_message "$vol: $p is not a file"; exit 1 }
				bspatch "$f" patch.tmp "$ps/payload/$pl" || { user_message "$vol: bspatch failed for $p"; exit 1 }
				[[ -w "$f" ]] || chmod u+w "$f"
				cat patch.tmp > "$f"
				chmod $mode "$f";;               # a write by a non-root user clears setuid: set Apple's mode again
			(S)	[[ -f "$f" && ! -L "$f" ]] || { user_message "$vol: $p is not a file"; exit 1 }
				bspatch "$f" patch.tmp "$ps/payload/$pl" || { user_message "$vol: bspatch failed for $p"; exit 1 }
				rm -f "$f"                       # one name of a file Apple shares between bundles (hard links): only this name
				cp patch.tmp "$f"                # gets the new bytes, as its own file; the other names keep Apple's
				chmod $mode "$f";;
			(H)	;;                               # hard link of a file patched just before: already changed
			(N)	[[ -e "$f" || -L "$f" ]] && { user_message "$vol: $p already exists"; exit 1 }
				cp "$ps/payload/$pl" "$f"
				chmod $mode "$f";;
			(D)	[[ -d "$f" ]] || mkdir "$f"
				chmod $mode "$f";;
			(*)	user_message "bad patch set line: $op"; exit 1;;
			esac
			[[ $op == D ]] || print -r -- "$o  .$p" >> check_$vol.txt
			(( ++n % 500 )) || user_message "  $n changes"
		done < "$ps/manifest.tsv"
		rm -f patch.tmp
		user_message "  $n changes; checking every changed file"
		local list="$PWD/check_$vol.txt"
		( cd "$mp" && shasum -a 256 -c --quiet "$list" ) || { user_message "$vol.dmg: a changed file is not as expected"; exit 1 }
		rm -rf "$mp/.fseventsd"
		hdiutil detach "$mp" -quiet || { user_message "could not detach $vol.dmg"; exit 1 }
		trap - EXIT
		rmdir "$mp"
		rm check_$vol.txt
	done
	# created paths and split names (root:wheel on the iPhone)
	awk -F'\t' '$1 == "root" && ($2 == "N" || $2 == "D" || $2 == "S") { print $3 }' "$ps/manifest.tsv" > created_paths.txt
}

# stage26/: the files laid over the system on this model (artifacts/patchset/files.tsv), from Apple's files in deps/ plus this port's
# changes. Needs $model. Every file is then checked against its SHA-256.
function build_stage
{
	local ps="$artifacts_path/patchset" st="$PWD/stage26" m op p mode s sp sha pl
	typeset -A from=(se2 "$deps_path/se2files/files" 15 "$deps_path/15files/$size/files" 26 "$PWD/mnt_apple")
	user_message "putting the files of the $model_string together"
	rm -rf "${st:?}"; mkdir -p "$st" "$PWD/mnt_apple"
	awk -F'\t' -v b=$board 'index("," $1 ",", "," b ",")' "$ps/files.tsv" > model.tsv
	[[ -s model.tsv ]] || { user_message "no files listed for $board"; exit 1 }
	awk -F'\t' '$2 == "D" { print $3; next } { d = $3; if (sub(/\/[^\/]*$/, "", d)) print d }' model.tsv | LC_ALL=C sort -u | tr '\n' '\0' | ( cd "$st" && xargs -0 mkdir -p )
	hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$PWD/mnt_apple" "$deps_path/26images_23H250/$img_root" > /dev/null 2>&1 || { user_message "could not mount Apple's system image"; exit 1 }
	trap "hdiutil detach '$PWD/mnt_apple' -quiet 2> /dev/null" EXIT
	for s in se2 15 26
	do
		awk -F'\t' -v s=$s '$2 == "C" && $5 == s && $3 == $6 { print $6 }' model.tsv > from.txt
		[[ ! -s from.txt ]] || tar --no-mac-metadata --no-xattrs --no-fflags -cf - -C "$from[$s]" -T from.txt | { tar -xf - -C "$st" && cat > /dev/null }
	done
	while IFS=$'\t' read -r m op p mode s sp sha pl
	do
		case $op in
		(C)	[[ "$p" == "$sp" ]] || cp "$from[$s]/$sp" "$st/$p";;
		(P)	bspatch "$from[$s]/$sp" "$st/$p" "$ps/payload/$pl" || { user_message "bspatch failed for $p"; exit 1 };;
		(N)	bspatch /dev/null "$st/$p" "$ps/payload/$pl" || { user_message "could not write $p"; exit 1 };;
		(L)	zf_ln -s -- "$pl" "$st/$p";;
		esac
	done < model.tsv
	hdiutil detach "$PWD/mnt_apple" -quiet
	trap - EXIT
	rmdir "${PWD:?}/mnt_apple"
	find "$st" -type d -exec chmod 755 {} +
	find "$st" -type f -exec chmod 644 {} +
	awk -F'\t' '$4 == "755" && $2 != "D" { print $3 }' model.tsv | tr '\n' '\0' | ( cd "$st" && xargs -0 chmod 755 )
	xattr -cr "$st" 2> /dev/null || true
	awk -F'\t' '$2 != "L" && $2 != "D" { print $7 "  " $3 }' model.tsv > stage.sha256
	awk -F'\t' '$2 == "L" { print $3 "\t" $8 }' model.tsv | LC_ALL=C sort > stage.links
	check_tree "$st" stage.sha256 stage.links || { user_message 'the iPhone files are not as expected'; exit 1 }
}

# <folder> <sha256 list> <links list>: does the folder hold exactly these files and links?
function check_tree
{
	local a="$PWD/$2" bad=
	[[ "$(cd "$1" && find . -type f | wc -l | tr -d ' ')" == "$(wc -l < "$2" | tr -d ' ')" ]] || { user_message 'a different number of files'; bad=1 }
	( cd "$1" && shasum -a 256 -c --quiet "$a" ) >&2 || bad=1
	( cd "$1" && find . -type l -print0 | xargs -0 stat -f '%N%t%Y' | sed 's|^\./||' | LC_ALL=C sort ) | cmp -s - "$3" || { user_message 'the links differ'; bad=1 }
	[[ -z "$bad" ]]
}

# overlay.tar + the lists for reading it all back from the iPhone, and the checksums of the two shared library images
function build_overlay
{
	# system files belong to root, the built-in apps to user 501, like Apple's own
	tar --no-mac-metadata --no-xattrs --no-fflags --uid 0 --gid 0 --uname root --gname wheel --exclude './private/var/staged_system_apps' -cf overlay.tar -C stage26 .
	tar --no-mac-metadata --no-xattrs --no-fflags --uid 501 --gid 501 --uname mobile --gname mobile -rf overlay.tar -C stage26 ./private/var/staged_system_apps
	tar --numeric-owner -tvf overlay.tar | awk '{ w = index($0, "./private/var/staged_system_apps") ? 501 : 0; if (w) n++; if ($3 != w || $4 != w) bad++ } END { exit bad > 0 || n < 100 }' || { user_message 'the file package is wrong'; exit 1 }
	# read back: every file laid over the system + the image's own fixes. The built-in apps sit in another place until the first boot
	{ cat stage.sha256
	  awk -F'\t' 'NR == FNR { have["/" $3] = 1; next } $1 == "root" && $2 != "D" && ($8 ~ /^root\/F/ || $3 == "/usr/lib/dyld") && !($3 in have) { print $7 "  " substr($3, 2) }' model.tsv "$artifacts_path/patchset/manifest.tsv"
	} | sed 's|  private/var/staged_system_apps/|  staged_system_apps/|' > readback.sha256
	sed 's|^private/var/staged_system_apps/|staged_system_apps/|' stage.links | LC_ALL=C sort > readback.links
	{ cut -c67- readback.sha256; cut -f1 readback.links } > readback.txt
	sum_os="$(shasum -a 256 os.dmg | cut -c1-64)"
	sum_app="$(shasum -a 256 app.dmg | cut -c1-64)"
}

# <kernel to start from> <patch> <sha256 of the finished im4p> <out>: a kernel made with a patch and packed like Apple's (compressed: the
# boot loader has a size limit)
function build_kernel
{
	local raw="$PWD/kernel.raw" p="$PWD/kernel.im4p" n
	bspatch "$1" "$raw" "$2" || { user_message "bspatch failed for ${2:t}"; exit 1 }
	img4tool -c "$p" -t krnl --compression complzss "$raw" > /dev/null 2>&1 || { user_message "could not pack the kernel (${2:t})"; exit 1 }
	# without the description img4tool puts in (25 characters)
	n=$(( $(stat -f %z "$p") - 6 - 25 ))
	{ printf '3084%08x1604494d345016046b726e6c1600' $n | xxd -r -p; tail -c +46 "$p"; } > "$4.part"
	[[ "$(shasum -a 256 "$4.part" | cut -c1-64)" == "$3" ]] || { user_message "the kernel made with ${2:t} is not as expected"; exit 1 }
	mv "$4.part" "$4"
	rm "$raw" "$p"
}

# kernelcache.im4p, and kernelcache_split.im4p if the data has to be split. The Qualcomm kernel is a patch on the Intel one; the split ones
# (the iOS 18 port's) are patches on Apple's iPadOS 18.7.13 kernel for the iPad 7
function build_kernels
{
	local base=6cbf58bc00841c3e76af9c6731a6435a788088b9497c0cd8d675b37fceb0e028 sum
	user_message 'preparing the kernel'
	if [[ $modem == intel ]]
	then
		cp "$artifacts_path/kernelcache_intel.im4p" kernelcache.im4p
	else
		img4 -i "$artifacts_path/kernelcache_intel.im4p" -o kernel_intel.raw > /dev/null
		build_kernel kernel_intel.raw "$artifacts_path/kernelcache_qualcomm.bsdiff" 165a49a36c0db6d1e120dfd9f971df711dc7bd57a8eba4ebd65b73149462e0a8 "$PWD/kernelcache.im4p"
		rm ./kernel_intel.raw
	fi
	[[ -n "$split" ]] || return 0
	img4tool -e -o kernel18.fat "$deps_path/kernelcache18.$spoof.im4p" > /dev/null 2>&1 || true      # (a bad file is caught by its checksum)
	[[ -s kernel18.fat ]] || : > kernel18.fat
	if [[ "$(xxd -l 4 -p kernel18.fat)" == cafebabe ]]; then tail -c +29 kernel18.fat > kernel18.raw; else mv kernel18.fat kernel18.raw; fi      # Apple's one-part "universal" header
	[[ "$(shasum -a 256 kernel18.raw | cut -c1-64)" == $base ]] || { rm -f "${deps_path:?}/kernelcache18.${spoof:?}.im4p"; user_message "Apple's iPadOS 18 kernel is not as expected: run the script again to fetch it again"; exit 1 }
	sum=fe1e40896f1d7ed2de730927a4b8b26dddc3838aa2fecca5b68fe9f897745fc7; [[ $modem == intel ]] || sum=8bf0d7221f2eb9fc9dcc7656ebbe96b8f7ef12aa4aed81c182bbcdc1af9df386
	build_kernel kernel18.raw "$artifacts_path/split/kernelcache_$modem.bsdiff" $sum "$PWD/kernelcache_split.im4p"
	rm -f ./kernel18.fat ./kernel18.raw
}

# MARK: boot files (personalized with the onboard IM4M)

function copy_sep
{
	cp "$deps_path/custom_sep.im4p" sep-firmware.im4p
}

# same-length text in a binary, there exactly once: <file> <old> <new>
function put_text
{
	local at
	(( ${#2} == ${#3} )) || { user_message "put_text: $2 and $3 differ in length"; exit 1 }
	at=(${(f)"$(LC_ALL=C grep -abo -F -- "$2" "$1" | cut -d: -f1)"})
	(( $#at == 1 )) || { user_message "expected '$2' once in the boot loader, found it $#at times"; exit 1 }
	[[ "$(dd if="$1" bs=1 skip=$at count=${#2} 2> /dev/null)" == "$2" ]] || { user_message "could not find '$2' in the boot loader"; exit 1 }
	printf %s "$3" | dd conv=notrunc bs=1 seek=$at of="$1" 2> /dev/null
}

# preboot.tar and boot_new/ (llb.img4, im4m). All on the Mac
function build_boot_files
{
	user_message 'building the boot files'
	local key f fw=preboot/usr/standalone/firmware kc=preboot/System/Library/Caches/com.apple.kernelcaches
	case "$llb_family" in
		(d10) key=3a8d41070ef7f96788d1d3efa1057ff359bb663cc265853ea5c72dac0f06dc6686640ae93db6d3fc8c48edd42a606ad2;;
		(d11) key=184847ebde1fe89dc475c4db2e519e929e2e6101a21f275956881df6d056b6b761670b9afb0e4d9c84bf6bcba14d832e;;
	esac
	img4 -i "$deps_path/LLB.$llb_family.im4p" -o llb.bin -k $key > /dev/null 2>&1
	LC_ALL=C grep -qa iBoot llb.bin || { user_message 'the boot loader did not decrypt'; exit 1 }
	iBoot64Patcher llb.bin llb2.bin > llb.log 2>&1
	iBootpatch2 -RF -i llb2.bin -o llb3.bin >> llb.log 2>&1
	rm -rf ./preboot ./boot_new
	mkdir -p boot_new $fw/FUD $kc
	img4 -i kernelcache.im4p -M im4m -o $kc/kernelcachd > /dev/null
	img4 -i "$artifacts_path/devicetree/devicetree.$model.bin" -A -T dtre -M im4m -o $fw/devicetred.img4 > /dev/null
	img4 -i "$artifacts_path/AVE.im4p" -M im4m -o $fw/FUD/EVA.img4 > /dev/null
	img4 -i "$deps_path/AOP.im4p" -M im4m -o $fw/FUD/AOP.img4 > /dev/null
	img4 -i llb3.bin -A -T ibss -M im4m -o boot_new/llb.img4 > /dev/null
	cp im4m boot_new/im4m

	# The data split is one extra boot of Apple's 17.7 update ramdisk, with the iOS 18 port's kernel and device tree. Its files sit next
	# to iOS 26's under other names, and llb_split.img4 is the same boot loader asking for those names
	if [[ -n "$split" ]]
	then
		img4 -i kernelcache_split.im4p -M im4m -o $kc/kernelcachs > /dev/null
		img4 -i "$artifacts_path/split/devicetree.$model.bin" -A -T dtre -M im4m -o $fw/devicetres.img4 > /dev/null
		img4 -i "$deps_path/AVE18.im4p" -M im4m -o $fw/FUD/EVS.img4 > /dev/null
		cp llb3.bin llb4.bin
		put_text llb4.bin /com.apple.kernelcaches/kernelcachd /com.apple.kernelcaches/kernelcachs
		put_text llb4.bin /devicetred.img4 /devicetres.img4
		put_text llb4.bin EVA.img4 EVS.img4
		img4 -i llb4.bin -A -T ibss -M im4m -o boot_new/llb_split.img4 > /dev/null
	fi
	for f in boot_new/llb*.img4 preboot/**/*(.); do [[ "$(stat -f %z $f)" -gt 20000 ]] || { user_message "failed to build ${f:t}"; exit 1 }; done
	(( $(find preboot -type f | wc -l) == (${#split} ? 7 : 4) )) || { user_message 'boot files are missing'; exit 1 }
	tar --no-mac-metadata --no-xattrs --no-fflags --uid 0 --gid 0 -cf preboot.tar -C preboot .

	if [[ -n "$send_tickets" ]]
	then
		# next to the shared libraries: the iPhone's own ticket under each board's name, and iOS 18's root hashes and trust caches
		rm -rf ./cryptex; mkdir cryptex
		cp "$artifacts_path/split"/{os,app}.dmg.{root_hash,trustcache} cryptex/
		for f in $spoof d10ap d101ap d11ap d111ap; do cp im4m "cryptex/apticket.$f.$ecid.im4m"; done
		tar --no-mac-metadata --no-xattrs --no-fflags --uid 0 --gid 0 -cf cryptex.tar -C cryptex .
	fi
}

# MARK: device info (over ssh)

function get_boot_info
{
	rm -f ./SystemVersion.plist
	user_message 'copying ticket'

	ios_ssh cat /dev/disk1 > disk1.bin
	img4 -i disk1.bin -m im4m > /dev/null
	[[ -s im4m ]] || { user_message 'failed to read the onboard IM4M'; exit 1 }

	user_message 'mounting volumes'

	# preboot is disk0s1s6 on an iPhone 7 with iOS 15; the long folder it names holds the kernel, device tree and firmware
	ios_ssh /sbin/mount_apfs -o ro /dev/disk0s1s6 /mnt6
	preboot_folder="$(ios_ssh cat /mnt6/active)"
	ios_ssh /sbin/umount /mnt6
	[[ -n "$preboot_folder" ]] || { user_message 'failed to get preboot folder name (preboot not at disk0s1s6?)'; exit 1 }

	# iOS 15's system volume is disk0s1s1. Only that one is read: mounting an encrypted Data volume hangs on this ramdisk (no SEP).
	# No SystemVersion.plist on it = an earlier install removed iOS 15
	local build=
	sys15_removed=
	if ios_ssh_try /sbin/mount_apfs -o ro /dev/disk0s1s1 /mnt1 > /dev/null 2>&1
	then
		if ios_ssh_try test -e /mnt1/System/Library/CoreServices/SystemVersion.plist
		then
			ios_ssh cat /mnt1/System/Library/CoreServices/SystemVersion.plist > SystemVersion.plist
			build="$(/usr/libexec/PlistBuddy -c 'Print :ProductBuildVersion' SystemVersion.plist 2> /dev/null || true)"
		else
			sys15_removed=1
		fi
		ios_ssh /sbin/umount /mnt1
	fi
	if [[ -n "$sys15_removed" ]]
	then
		user_message 'note: the iOS 15 system volume is empty (removed by an earlier install)'
		build=removed-15
	elif [[ -z "$build" ]]
	then
		user_message 'note: could not read the system version; make sure it is 15.8.8'
	elif [[ "$build" != $required_build ]]
	then
		user_message "the iPhone must be on iOS 15.8.8 ($required_build); found '$build'"
		exit 1
	fi

	function swap_8_hex_bytes
	{
		echo "${1:14:2}${1:12:2}${1:10:2}${1:8:2}${1:6:2}${1:4:2}${1:2:2}${1:0:2}"
	}

	ecid="$(swap_8_hex_bytes "$(img4 -i disk1.bin -q ECID)" | sed 's/^0*//;y/abcdef/ABCDEF/')"
	[[ -n "$ecid" ]] || { user_message 'failed to get ecid'; exit 1 }

	user_message "detected $model_string ($model) on $build"

	persistent_path="${boot_base}_$ecid"
	detect_data_split
}

# vol_name <n>: the APFS volume name of disk0s1s<n>, read without mounting (apfs.util prints it and exits 255)
function vol_name
{
	local o
	o="$(ios_ssh_try "/System/Library/Filesystems/apfs.fs/apfs.util -p disk0s1s$1 2> /dev/null; true" | tr -d '\r' | head -1)"
	[[ -n "$o" && "$o" != *[Uu]sage* ]] || o="$(ios_ssh_try "/System/Library/Filesystems/apfs.fs/apfs.util -p /dev/disk0s1s$1 2> /dev/null; true" | tr -d '\r' | head -1)"
	[[ "$o" == *[Uu]sage* ]] && o=
	echo "$o"
}

# sets $data_split = yes (a volume named User exists), no (the names are readable, no User), or unknown
function detect_data_split
{
	local n nm names= hidden=
	data_split=unknown
	for n in {1..15}
	do
		ios_ssh_try test -e /dev/disk0s1s$n || continue
		nm="$(vol_name $n)"
		[[ -n "$nm" ]] || continue
		names+="s$n=$nm "
		[[ "$nm" == User ]] && data_split=yes
		[[ "$nm" == AppleAPFSVolume ]] && hidden=1
	done
	# "AppleAPFSVolume" = the 15.8.8 ramdisk can't read that volume's name (Data once 17/18 has used it): not a "no"
	[[ $data_split == unknown && -n "$names" && -z "$hidden" ]] && data_split=no
	user_message "APFS volumes: ${names:-<names not readable>} -> data already split: $data_split"
}

# MARK: install

# invert_harmless LOG: does this failed apfs_invert log hold only the complaints a 17/18 Data split causes? Once 17/18 has
# used the phone, the encrypted User volume (s2) has object map entries with a flag (0x100) newer than this iOS 15.8.8 tool,
# and an encrypted doc-id tree the tool reads without the key. It counts each unknown flag as a problem and stops with 22
# before writing anything (first seen 2026-12-22, D101, 18.7.12 -> 18.7.13). Any other complaint = no.
function invert_harmless
{
	grep -q 'nx_mount returned 22' "$1" || return 1
	grep -q 'unknown flags are set: 0x1[02]4' "$1" || return 1
	# nothing past the outer mount: the tool had not started to write
	! grep -qE 'Getting image dstream info|Copying inner volume' "$1" || return 1
	# every checksum complaint must be about an encrypted tree (object type 0x10000002)
	local bad="$(grep -c 'obj_checksum_verify:[0-9]*: .* failed' "$1")" enc="$(grep -c 'type 0x10000002/0x22 .*error verifying checksum' "$1")"
	[[ "$bad" == "$enc" ]] || return 1
	! grep -E 'nx_check|nx_corruption|obj_|spaceman|error|fail|corrupt' "$1" | grep -qvE \
		-e 'nx_check_omap:[0-9]+: disk0s1s[0-9]+ omap entry [0-9]+:[0-9]+ unknown flags are set: 0x1[02]4\r?$' \
		-e "nx_check:[0-9]+: .* skipping check of fs.* because it's encrypted" \
		-e 'obj_checksum_verify:[0-9]+: disk0s1s[0-9]+ failed: cksum' \
		-e 'nx_corruption_detected_int:[0-9]+: disk0s1 Container corruption detected by obj_checksum_verify' \
		-e 'obj_read:[0-9]+: .* type 0x10000002/0x22 .* error verifying checksum' \
		-e 'nx_check:[0-9]+: .* unable to get doc-id tree: 92' \
		-e 'nx_mount:[0-9]+: disk0s1 failed nx_check sanity: 22'
}

# invert_system_volume N: unpack root.dmg into the volume. With the tool's consistency check first; without it (-f) only when
# the check stopped on nothing but the known harmless complaints.
function invert_system_volume
{
	local tool=/System/Library/Filesystems/apfs.fs/apfs_invert
	if ios_ssh_try $tool -d /dev/disk0s1 -s $1 -n root.dmg > invert.log 2>&1
	then
		tail -n 25 invert.log
		return 0
	fi
	if invert_harmless invert.log
	then
		user_message "the iOS 15 tool does not know $(grep -c 'unknown flags are set' invert.log | tr -d ' ') entries iOS 17/18 made (harmless); going on without its check"
		if ios_ssh_try $tool -f -d /dev/disk0s1 -s $1 -n root.dmg > invert2.log 2>&1
		then
			tail -n 25 invert2.log
			return 0
		fi
		mv invert2.log invert.log
	fi
	cp invert.log "$P/invert_failed.log" 2> /dev/null || true
	tail -n 30 invert.log
	user_message "unpacking the system failed. Full log: $P/invert_failed.log"
	exit 1
}

# read-only look at the iPhone: stock iOS 15.8.8, or a system from these scripts to replace? Does it hold everything this script relies on?
function check_phone
{
	user_message 'checking the iPhone (nothing is changed)'
	local t n nm devs free need build=
	for t in /sbin/newfs_apfs /sbin/mount_apfs /sbin/umount /usr/sbin/nvram /usr/sbin/chown /usr/bin/tar /System/Library/Filesystems/apfs.fs/apfs_invert
	do ios_ssh_try test -e $t || { user_message "the install environment has no $t; nothing was changed"; exit 1 }; done
	# by name, not by the nvram setting: that one can survive a restore to iOS 15
	sys_vol= fresh= split= send_tickets= ios15= old_version= tight=
	devs="$(ios_ssh 'ls /dev; echo listed')"
	[[ "$devs" == *listed && "$devs" == *disk0s1s6* ]] || { user_message 'could not list the volumes; nothing was changed'; exit 1 }
	for n in {7..15}
	do
		[[ $'\n'"$devs"$'\n' == *$'\n'disk0s1s$n$'\n'* ]] || continue
		nm="$(vol_name $n)"
		[[ -n "$nm" ]] || { user_message "could not read the name of volume $n; nothing was changed"; exit 1 }
		[[ "$nm" != Xystem ]] || { sys_vol=disk0s1s$n; break }
	done
	[[ -n "$sys15_removed" || ! -s SystemVersion.plist ]] || build="$(/usr/libexec/PlistBuddy -c 'Print :ProductBuildVersion' SystemVersion.plist 2> /dev/null || true)"
	ios_ssh /sbin/mount_apfs -o ro /dev/disk0s1s6 /mnt6
	if [[ "$build" == $required_build ]] && ios_ssh_try test -s /mnt6/$preboot_folder/System/Library/Caches/com.apple.kernelcaches/kernelcache; then ios15=1; fi
	if [[ -z "$sys_vol" ]]
	then
		fresh=1
		[[ -n "$ios15" ]] || { user_message "this iPhone has neither a working iOS 15.8.8 nor a system from these scripts. Restore iOS 15.8.8 ($required_build) first; nothing was changed"; exit 1 }
		need=$(( ($(stat -f %z "$deps_path/26images_23H250/$img_root") + $(stat -f %z "$deps_path/26images_23H250/$img_os") + $(stat -f %z "$deps_path/26images_23H250/$img_app") + 5300000000) / 1024 ))
		free="$(ios_ssh_try df -k /mnt6 2> /dev/null | awk 'NR == 2 { print $4 }')" || true
		if [[ "$free" == <-> ]]
		then
			# iOS 15 itself is about 7 GB (6.5 counted): with that gone first, is it enough?
			if (( free < need )); then
				(( free + 6500000 >= need )) || { user_message "only $(( free / 1000000 )) GB are free on the iPhone. About $(( need / 1000000 + 1 )) GB are needed, and removing iOS 15 frees only about 7; nothing was changed"; exit 1 }
				tight=1
			fi
		else user_message "note: could not read the free space; about $(( need / 1000000 + 1 )) GB are needed"
		fi
	else
		ios_ssh /sbin/mount_apfs -o ro /dev/$sys_vol /mnt8
		ios_ssh 'if [ -e /mnt8/System/Library/CoreServices/SystemVersion.plist ]; then cat /mnt8/System/Library/CoreServices/SystemVersion.plist; else echo none; fi' > old.plist
		old_version="$(/usr/libexec/PlistBuddy -c 'Print :ProductVersion' old.plist 2> /dev/null || true)"
		ios_ssh /sbin/umount /mnt8
		case "$old_version" in
			(18.*|26.*) ;;
			('') [[ "$(head -1 old.plist)" == none ]] || { user_message 'could not read the installed version; nothing was changed'; exit 1 }; old_version='unfinished';;
			(*) user_message "found iOS $old_version, expected 18 or 26; nothing was changed"; exit 1;;
		esac
	fi
	# Data + User? "unknown" = 17 or later has used the data already; the split tool also checks, and leaves a split iPhone alone
	if [[ $data_split != yes ]] && [[ -n "$fresh" || $data_split == no || -e "$persistent_path/needs_split" ]]; then split=1; fi
	for t in os.dmg.root_hash os.dmg.trustcache app.dmg.root_hash app.dmg.trustcache apticket.$model.$ecid.im4m
	do ios_ssh_try test -s /mnt6/cryptex1/current/$t || send_tickets=1; done
	# the modem's own firmware and factory files, looked at before anything is changed
	t=Mav16; [[ $modem != intel ]] || t=ICE16
	ios_ssh_try test -d /mnt6/$preboot_folder/usr/local/standalone/firmware/Baseband/$t || { user_message "the modem firmware ($t) is not on this iPhone; nothing was changed"; exit 1 }
	ios_ssh_try /sbin/mount_apfs -o ro /dev/disk0s1s5 /mnt5 > /dev/null 2>&1 || true
	ios_ssh_try test -d /mnt5/FactoryData/System/Library/Caches/com.apple.factorydata || { user_message "the iPhone's factory files were not found; nothing was changed"; exit 1 }
	ios_ssh /sbin/umount /mnt5
	ios_ssh /sbin/umount /mnt6
}

# iOS 15's kernel: starting iOS 15 after the data split could damage the data. /mnt6 = the boot volume
function disable_15
{
	local kc=/mnt6/$preboot_folder/System/Library/Caches/com.apple.kernelcaches
	ios_ssh rm -f $kc/kernelcache $kc/kernelcache.bak
}

function remove_15
{
	user_message 'removing iOS 15'
	ios_ssh_try /sbin/newfs_apfs disk0s1s1
}

function do_install
{
	local cur=/mnt6/cryptex1/current fw=/usr/local/standalone/firmware state before after
	unfinished="${persistent_path}_unfinished"
	if [[ -n "$ios15" ]]; then echo ios15 > "$unfinished"; else echo erased > "$unfinished"; fi
	if [[ -n "$fresh" ]]
	then
		user_message 'making a volume for iOS 26'
		before="$(ios_ssh ls /dev | grep -E '^disk0s1s[0-9]+$' | sort)"
		ios_ssh_try /sbin/newfs_apfs -A -D -o role=r -v Xystem /dev/disk0s1 || { user_message 'could not make the volume'; exit 1 }
		sleep 2
		after="$(ios_ssh ls /dev | grep -E '^disk0s1s[0-9]+$' | sort)"
		sys_vol="$(comm -13 <(echo "$before") <(echo "$after"))"
		[[ "$sys_vol" == disk0s1s<7-> && "$(vol_name ${sys_vol##*s})" == Xystem ]] || { user_message "could not identify the new volume (found '$sys_vol')"; exit 1 }
		if [[ -n "$tight" ]]      # after the new volume exists, so that a stopped install can always be run again
		then
			echo erased > "$unfinished"
			ios_ssh /sbin/mount_apfs /dev/disk0s1s6 /mnt6
			disable_15
			ios_ssh /sbin/umount /mnt6
			remove_15 || { user_message 'iOS 15 could not be removed, so there is not enough space'; exit 1 }
		fi
	else
		user_message "erasing the old system on /dev/$sys_vol"
		ios_ssh_try /sbin/newfs_apfs -D -o role=r -v Xystem /dev/$sys_vol || { user_message "could not erase /dev/$sys_vol"; exit 1 }
	fi
	ios_ssh /sbin/mount_apfs /dev/$sys_vol /mnt8
	state="$(ios_ssh 'if [ -e /mnt8/System ]; then echo system; else echo empty; fi')"
	[[ "$state" == empty ]] || { user_message 'the old system is still there after erasing'; exit 1 }

	user_message 'sending the system (11 GB, slow)'
	ios_scp_to root.dmg /mnt8/root.dmg
	ios_ssh /sbin/umount /mnt8
	user_message 'unpacking the system (slow)'
	invert_system_volume ${sys_vol##*s}
	ios_ssh /sbin/mount_apfs /dev/$sys_vol /mnt8
	ios_ssh /sbin/mount_apfs /dev/disk0s1s6 /mnt6
	ios_scp_to created_paths.txt /mnt8/.created_paths.txt
	ios_ssh 'cd /mnt8 && while IFS= read -r p; do /usr/sbin/chown -h 0:0 ".$p" || exit 1; done < /mnt8/.created_paths.txt'

	user_message 'sending the shared libraries (6 GB, slow)'
	ios_ssh mkdir -p $cur /mnt6/Cryptexes/OS /mnt6/Cryptexes/App
	ios_ssh rm -f $cur/os.dmg $cur/app.dmg              # the old system's, first: frees their space
	ios_scp_to os.dmg $cur/os.dmg
	ios_scp_to app.dmg $cur/app.dmg

	user_message 'adding the iPhone 7 files and boot files'
	ios_ssh rm -rf /mnt8/Library/Audio/Plug-Ins/HAL/VirtualAudio.plugin
	ios_ssh rm -rf /mnt8/private/var/staged_system_apps/KaleidoscopePosterApp.app
	ios_scp_to overlay.tar /mnt8/overlay.tar
	ios_scp_to preboot.tar /mnt8/preboot.tar
	ios_ssh /usr/bin/tar -xpf /mnt8/overlay.tar -C /mnt8 -m --no-overwrite-dir
	ios_ssh /usr/bin/tar -xf /mnt8/preboot.tar -C /mnt6/$preboot_folder -m --no-overwrite-dir
	if [[ -n "$send_tickets" ]]; then ios_scp_to cryptex.tar /mnt8/cryptex.tar; ios_ssh /usr/bin/tar -xf /mnt8/cryptex.tar -C $cur -m --no-overwrite-dir; fi
	ios_ssh rm -f /mnt8/overlay.tar /mnt8/preboot.tar /mnt8/cryptex.tar
	ios_ssh mkdir -p /mnt8/portdiag                     # the split tool finds the system volume by this folder
	# modem firmware folder: 26 lacks the link older systems have
	ios_ssh "if [ -d /mnt6/$preboot_folder$fw/Baseband ] && [ ! -e /mnt8$fw ] && [ ! -L /mnt8$fw ]; then mkdir -p /mnt8${fw:h} && ln -s /private/preboot/$preboot_folder$fw /mnt8$fw; fi"
	link_modem_files
	# where the data volume won't hide it; a one-time script moves it back at first boot
	ios_ssh 'if [ ! -d /mnt8/staged_system_apps ]; then mv /mnt8/private/var/staged_system_apps /mnt8/staged_system_apps; fi'
	ios_scp_to readback.txt /mnt8/.readback.txt

	verify_install || { user_message 'STOP: the iPhone does not hold what was sent. Do not boot it; run the install again'; exit 1 }
	ios_ssh rm -f /mnt8/.created_paths.txt /mnt8/.readback.txt
	ios_ssh /usr/sbin/nvram p1-fakefs-rootdev=disk1s${sys_vol##*s}
	[[ -z "$split" ]] || touch boot_new/needs_split
	# everything is there: only now iOS 15 goes
	echo erased > "$unfinished"
	disable_15
	ios_ssh /bin/sync
	ios_ssh /sbin/umount /mnt6
	ios_ssh /sbin/umount /mnt8
	rm -rf "${persistent_path:?}"
	mv boot_new "$persistent_path"
	rm -f "${unfinished:?}"
	if [[ -n "$ios15" && -z "$tight" ]] && user_prompt_yes_no 'iOS 15 is turned off. remove it completely? (frees about 7 GB; nothing here needs it)'
	then
		remove_15 || user_message 'note: iOS 15 could not be removed; it only takes space'
		ios_ssh /bin/sync
	fi
	ios_ssh_try /sbin/reboot || true
}

# iOS 26 sees the modem as a newer iPhone's (Intel: ICE17, chip 65; Qualcomm: Mav17), so those names must lead to this modem's own files
# (ICE16, chip 60; Mav16): the firmware folder, a link per firmware file next to it, and the factory files. Existing ones are kept
function link_modem_files
{
	local b=/mnt6/$preboot_folder/usr/local/standalone/firmware/Baseband d=/mnt5/FactoryData/System/Library/Caches/com.apple.factorydata n
	local old=Mav16 new=Mav17 oid=009540E1 nid=0003B0E1
	[[ $modem != intel ]] || { old=ICE16; new=ICE17; oid=00000060; nid=00000065 }
	user_message 'linking the modem files'
	ios_ssh_try /sbin/mount_apfs /dev/disk0s1s5 /mnt5 > /dev/null 2>&1 || true
	ios_ssh "cd $b && { [ -e $new ] || ln -sfn $old $new; } && for f in $old/*; do n=\${f#$old/}; [ -e \$n ] || ln -sfn \$f \$n || exit 1; done"
	ios_ssh "cd $d && for k in bbcl bbpc bbpv; do for f in \$k-$oid-*; do [ -e \$f ] || continue; n=\$k-$nid-\${f#\$k-$oid-}; [ -e \$n ] || ln -sfn \$f \$n || exit 1; done; done"
	n="$(ios_ssh "cd $b && [ -d $new ] && for f in $old/*; do [ -e \${f#$old/} ] || echo missing; done; cd $d && for k in bbcl bbpc bbpv; do for f in \$k-$oid-*; do [ -e \$f ] || continue; [ -e \$k-$nid-\${f#\$k-$oid-} ] || echo missing; done; done; echo checked")"
	ios_ssh /sbin/umount /mnt5
	[[ "$n" == checked ]] || { user_message 'the modem links could not be made'; exit 1 }
}

# remount read-only and compare everything that was sent with this Mac's copy
function verify_install
{
	local bad= rel want got owned
	user_message 'reading everything back (several minutes)'
	ios_ssh /bin/sync
	ios_ssh /sbin/umount /mnt8
	ios_ssh /sbin/umount /mnt6
	ios_ssh /sbin/mount_apfs -o ro /dev/disk0s1s6 /mnt6
	ios_ssh /sbin/mount_apfs -o ro /dev/$sys_vol /mnt8
	for rel in ${(f)"$(cd preboot && find . -type f | sed 's|^\./||')"}
	do
		want="$(shasum -a 256 < "preboot/$rel")"
		got="$(ios_ssh cat "/mnt6/$preboot_folder/$rel" | shasum -a 256)"
		[[ "$want" == "$got" ]] || { user_message "copy differs: $rel"; bad=1 }
	done
	for rel want in os.dmg $sum_os app.dmg $sum_app
	do
		got="$(ios_ssh cat /mnt6/cryptex1/current/$rel | shasum -a 256 | cut -c1-64)"
		[[ "$want" == "$got" ]] || { user_message "copy differs: $rel"; bad=1 }
	done
	if [[ -n "$send_tickets" ]]
	then
		for rel in cryptex/*(.)
		do
			want="$(shasum -a 256 < $rel)"
			got="$(ios_ssh cat "/mnt6/cryptex1/current/${rel:t}" | shasum -a 256)"
			[[ "$want" == "$got" ]] || { user_message "copy differs: ${rel:t:r:r}"; bad=1 }
		done
	fi
	rm -rf ./readback; mkdir readback
	ios_ssh 'cd /mnt8 && COPYFILE_DISABLE=1 /usr/bin/tar -cf - -T /mnt8/.readback.txt' | { tar -xf - -C readback --exclude '._*' && cat > /dev/null } || bad=1
	check_tree readback readback.sha256 readback.links || bad=1
	rm -rf ./readback
	[[ "$(ios_ssh ls /mnt8/staged_system_apps | wc -l | tr -d ' ')" -ge 49 ]] || { user_message 'the built-in apps are missing'; bad=1 }
	owned="$(ios_ssh 'cd /mnt8 && while IFS= read -r p; do case "$p" in /private/var/staged_system_apps*) p="/${p#/private/var/}";; esac; /bin/ls -ldn ".$p" || exit 1; done < /mnt8/.created_paths.txt')" || bad=1
	[[ "$(echo "$owned" | wc -l | tr -d ' ')" == "$(wc -l < created_paths.txt | tr -d ' ')" && -z "$(echo "$owned" | awk '$3 != 0 || $4 != 0')" ]] || { user_message 'some files do not belong to the system user'; bad=1 }
	[[ -z "$bad" ]] || return 1
	user_message 'everything read back correctly'
	ios_ssh /sbin/umount /mnt8
	ios_ssh /sbin/umount /mnt6
	ios_ssh /sbin/mount_apfs /dev/disk0s1s6 /mnt6
	ios_ssh /sbin/mount_apfs /dev/$sys_vol /mnt8
}

# one boot of Apple's 17.7 update ramdisk: Data -> Data + User, once per iPhone. With the iOS 18 port's KPF and settings and the plain
# iPad 7 sepOS
function split_data
{
	local keep="$persistent_path"
	[[ -s "$keep/llb_split.img4" ]] || { user_message 'the boot files for the data split are missing: run the install again'; exit 1 }
	get_split_deps
	user_message "preparing the data volume: Apple's own update tool splits it in two (once per iPhone; nothing is erased)"
	rm -rf ./split_boot; mkdir split_boot
	cp "$keep/llb_split.img4" split_boot/llb.img4
	cp "$deps_path/rd17.dmg" rd17.dmg
	cp -f "$artifacts_path/split/checkra1n-kpf-pongo" checkra1n-kpf-pongo
	cp "$deps_path/sep-firmware.$spoof.im4p" sep-firmware.im4p
	rd_file=rd17.dmg boot_args='-v rd=md0 wdt=-1' p1_flags=0x4000001 persistent_path="$PWD/split_boot"
	boot_device
	persistent_path="$keep"
	user_message 'watch the iPhone. It takes a few minutes, ends with a summary, and restarts 30 seconds later. Take a photo of the summary.'
	user_message 'Good: "commit" with 0 after "apfs_migrator REAL SPLIT finished: rc 0", or "User volume exists: migrator NOT run".'
	if user_prompt_yes_no 'did it show one of these?'
	then
		rm -f "${keep:?}/needs_split"
		user_message 'the data is ready. run the script again to boot iOS 26'
	else
		user_message 'do not boot iOS 26 yet. To try the split again, run the script again and choose to boot'
		exit 1
	fi
}

# MARK: boot an installed iPhone

function boot_device
{
	[[ -s "$persistent_path/llb.img4" ]] || { user_message "llb.img4 missing or empty: $persistent_path/llb.img4"; exit 1 }

	while true
	do
		user_dfu_helper

		openra1n "$PWD/Pongo.bin" || true
		sleep 5

		local st="$(irecovery -q 2> /dev/null | tr '\n' ' ')"
		if [[ "$st" != *'MODE: DFU'* ]]
		then
			user_message "something went wrong with pwndfu, please retry (irecovery -q: $st)"
			continue
		fi

		# after the LLB the iPhone leaves DFU for the download mode palera1n drives: touch nothing on USB until palera1n runs
		local yolo_err
		yolo_err="$(irecovery -f "$persistent_path/llb.img4" 2>&1 1>/dev/null)" || true
		[[ -n "$yolo_err" ]] && user_message "irecovery -f said: $yolo_err"

		break
	done

	palera1n-macos-universal -f -p -k Pongo.bin

	local sep_stage="/send sep_racer
modload
/send sep-firmware.im4p
sep payload
sep sep_flag 0x12
sep pwn
"
	local overlay_stage="
/send binpack.dmg
overlay
"
	[[ -n "$rd_file" ]] && overlay_stage=   # Apple's ramdisk as root (the data split): no palera1n binpack

	pongoterm <<< "$sep_stage
/send checkra1n-kpf-pongo
modload
palera1n_flags $p1_flags

/send ${rd_file:-ramdisk.dmg}
ramdisk
$overlay_stage
xargs $boot_args

xfb
bootx" 2>&1 | while read line
	do
		echo "$line"
		if [[ "$line" == *'[Disconnected]'* ]]
		then
			killall pongoterm
		fi
	done
}

# MARK: main

function main
{
	check_and_get_deps

	boot_dirs=("$boot_base"_*(N/))
	if (( $#boot_dirs )) && user_prompt_yes_no 'boot an already installed iPhone?'
	then
		user_dfu_helper
		check_model
		persistent_path="${boot_base}_$(get_dfu_ecid)"

		[[ ! -e "${persistent_path}_unfinished" ]] || { user_message 'the last install on this iPhone did not finish: run the script again and install'; exit 1 }
		[[ -s "$persistent_path/llb.img4" ]] || { user_message 'no boot files found for this iPhone'; exit 1 }
		get_model_deps

		if [[ -e "$persistent_path/needs_split" ]]
		then
			split_data
			exit 0
		fi

		copy_sep
		boot_device

		user_message 'all done!'
		exit 0
	fi

	user_message 'before proceeding, please make sure that'
	user_message '• important data is backed up: iOS 26 upgrades it, and going back can mean erasing everything'
	user_message "• the iPhone has iOS 15.8.8 ($required_build) as its base, set up and activated, or already runs iOS 18 or 26 from these scripts"
	user_message '• \e[4mno passcode\e[24m and no Touch ID are set'
	user_message '• about 20 GB is free on the iPhone (13 GB if iOS 15 may be removed first; 15 GB to replace iOS 18 or 26)'
	user_message '• the Mac stays awake and the cable stays in: it takes a while'

	check_install_deps
	user_dfu_helper
	check_model
	get_model_deps
	get_15_files
	boot_ssh_ramdisk
	get_boot_info
	check_phone
	[[ -z "$split" ]] || { get_split_deps; get_split_kernel }
	build_kernels
	build_images
	build_stage
	build_overlay
	build_boot_files

	if [[ -z "$fresh" ]]
	then
		[[ "$old_version" == unfinished ]] && user_message "this erases the unfinished install on $sys_vol" || user_message "this erases the iOS $old_version install on $sys_vol"
	elif [[ -n "$tight" ]]
	then
		user_message 'there is not enough space to keep iOS 15 during the install: this removes iOS 15 first'
		user_message 'if the install then stops halfway, the iPhone cannot start until you have run it again to the end'
	else
		user_message 'iOS 15 is turned off only when everything has been copied and checked'
	fi
	user_message 'your apps, photos and settings are not touched now, but iOS 26 upgrades them on its first boot. That cannot be undone'
	if ! user_prompt_yes_no 'ready to install. really do it?'
	then
		user_message 'the iPhone has not been modified'
		ios_ssh_try /sbin/reboot || true
		exit 0
	fi

	do_install
	rm -f ./root.dmg ./os.dmg ./app.dmg ./overlay.tar
	user_message 'iOS 26 is installed'

	if [[ -n "$split" ]]
	then
		user_message 'one more step before the first boot: the data volume has to be split in two. The iPhone needs DFU again for it'
		if user_prompt_yes_no 'do it now?'
		then
			split_data
			exit 0
		fi
		user_message 'OK. it is done the next time you run the script to boot'
	fi
	user_message 'all done! run the script again to boot iOS 26'
}

# RUN_TOOL_NO_MAIN=1 (tests): define everything, run nothing
[[ -n "$RUN_TOOL_NO_MAIN" ]] && return 0
main
