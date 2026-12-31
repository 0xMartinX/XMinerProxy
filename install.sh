#!/usr/bin/env bash
# XMiner 服务管理，兼容早期系统安装。控制服务需要 Linux、root 和 systemd。
set -uo pipefail

SCRIPT_PATH="${BASH_SOURCE[0]}"
APP_DIR='/root/xminer'
case "$SCRIPT_PATH" in
    /dev/fd/*|/proc/*/fd/*)
        # 进程替换是管道入口；保留描述符，不能按普通脚本解析符号链接。
        SCRIPT_DIR="$APP_DIR" ;;
    *)
        if [[ -L "$SCRIPT_PATH" ]]; then SCRIPT_PATH="$(readlink -f -- "$SCRIPT_PATH")" || exit 1; fi
        SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)" || exit 1
        SCRIPT_PATH="$SCRIPT_DIR/$(basename -- "$SCRIPT_PATH")" ;;
esac
BIN="$APP_DIR/xminer"
DATA_DIR="$APP_DIR/data"
MARKER="$APP_DIR/.xminer-portable"
SERVICE_NAME='xminer.service'
SERVICE_FILE='/etc/systemd/system/xminer.service'
RAW_BASE_URL='https://raw.githubusercontent.com/0xMartinX/XMinerProxy/main'
MANAGEMENT_SCRIPT_URL="$RAW_BASE_URL/install.sh"
LATEST_VERSION_URL='https://api.github.com/repos/0xMartinX/XMinerProxy/contents/Linux?ref=main'
VERSION_URL_TEMPLATE="$RAW_BASE_URL/Linux/xminer-{version}"
LATEST_VERSION=''
# Empty custom URLs retain the local-package workflow for offline/manual use.
INSTALL_URL=''
UPDATE_URL=''
CLI_LINK='/usr/local/bin/xminerctl' # 仅在卸载时清理旧脚本创建的本安装链接。
SYSCTL_FILE='/etc/sysctl.d/99-xminer-optimize.conf'
LIMITS_FILE='/etc/security/limits.d/99-xminer.conf'
SYSTEM_BIN='/usr/local/bin/xminer'
SYSTEM_DATA_DIR='/var/lib/xminer'
SERVICE_KIND='none'
PROGRESS_ACTIVE=0
STARTUP_READINESS='unchecked'
BLUE='' GREEN='' YELLOW='' RED='' WHITE='' RESET='' BOLD='' DIM=''
if [[ -t 1 && "${TERM:-dumb}" != dumb && -z "${NO_COLOR+x}" ]]; then
    BLUE=$'\033[34m' GREEN=$'\033[32m' YELLOW=$'\033[33m' RED=$'\033[31m'
    WHITE=$'\033[37m'
    RESET=$'\033[0m' BOLD=$'\033[1m' DIM=$'\033[2m'
fi

error() { progress_finish; printf '%s错误：%s%s\n' "$RED" "$*" "$RESET" >&2; return 1; }
info() { printf '%s%s%s\n' "$GREEN" "$*" "$RESET"; }

progress_update() {
    local current="$1" total="$2" label="$3" width=24 filled percent i
    [[ -t 1 && "${TERM:-dumb}" != dumb && "$total" -gt 0 ]] || return 0
    percent=$((current * 100 / total))
    filled=$((current * width / total))
    PROGRESS_ACTIVE=1
    printf '\r\033[K%s  [' "$BLUE"
    for ((i = 0; i < width; i++)); do
        if ((i < filled)); then printf '█'; else printf '░'; fi
    done
    printf '] %3d%% %s%s' "$percent" "$label" "$RESET"
}

progress_finish() {
    if [[ "$PROGRESS_ACTIVE" == 1 ]]; then
        printf '\n'
        PROGRESS_ACTIVE=0
    fi
}

require_host() {
    [[ "$(uname -s)" == Linux ]] || { error '请在 Linux 服务器上运行。'; return 1; }
    [[ "$(id -u)" == 0 ]] || { error '请使用 sudo bash install.sh。'; return 1; }
    if ! command -v systemctl >/dev/null 2>&1 || ! systemctl show-environment >/dev/null 2>&1; then
        error '需要正在运行的 systemd，当前系统无法登记开机自启。'; return 1
    fi
}

validate_paths() {
    [[ "$SERVICE_KIND" == legacy ]] && return 0
    case "$APP_DIR" in
        ''|/|/etc|/usr|/var|/home|/root|/tmp|/opt|/bin|/sbin|/usr/bin|/usr/local|/var/lib)
            error '请将文件放进独立的 XMiner 文件夹。'; return 1 ;;
    esac
    [[ "$APP_DIR" == /* && "$APP_DIR" != *$'\n'* && "$APP_DIR" != *$'\r'* ]] || {
        error '安装目录必须是有效绝对路径，不能包含换行。'; return 1;
    }
    [[ "$BIN" == "$APP_DIR/xminer" && "$DATA_DIR" == "$APP_DIR/data" && "$MARKER" == "$APP_DIR/.xminer-portable" ]] || {
        error '程序或数据路径不属于当前安装目录。'; return 1;
    }
    [[ ! -L "$DATA_DIR" && ! -L "$BIN" && ! -L "$MARKER" && ! -L "$APP_DIR/xminer.conf" && ! -L "$APP_DIR/xminer.conf.transaction" ]] || {
        error '程序、data 和安装标记不能是符号链接。'; return 1;
    }
    [[ ! -e "$DATA_DIR" || -d "$DATA_DIR" ]] || { error 'data 路径不是文件夹。'; return 1; }
    if [[ -e "$MARKER" ]]; then
        [[ -f "$MARKER" && "$(cat -- "$MARKER")" == "$APP_DIR" ]] || {
            error '安装标记与当前目录不一致；已登记的目录不能直接移动。'; return 1;
        }
    fi
}

owns_service() {
    [[ -f "$SERVICE_FILE" && ! -L "$SERVICE_FILE" ]] &&
        grep -Fxq -- '# XMiner portable service' "$SERVICE_FILE" &&
        grep -Fxq -- "# Directory: $APP_DIR" "$SERVICE_FILE"
}

# 仅识别已知系统安装，不执行 unit 或 EnvironmentFile 中的内容。
detect_legacy_service() {
    local details key value description='' user='' group='' command=''
    local expected="${SYSTEM_BIN} --data-dir ${SYSTEM_DATA_DIR}"
    SERVICE_KIND='none'
    [[ -f "$SERVICE_FILE" && ! -L "$SERVICE_FILE" ]] || return 1
    if grep -Fq -- '# XMiner portable service' "$SERVICE_FILE"; then return 1; fi
    details="$(awk '
        /^[[:space:]]*[#;]/ { next }
        { sub(/\r$/, ""); sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, "") }
        /^\[/ { section = $0; next }
        {
            split($0, parts, "="); key = parts[1]; sub(/[[:space:]]+$/, "", key)
            if ((section == "[Unit]" && key == "Description") ||
                (section == "[Service]" && (key == "User" || key == "Group" || key == "ExecStart"))) {
                if (seen[key]++) { invalid = 1; next }
                value = substr($0, index($0, "=") + 1); sub(/^[[:space:]]+/, "", value)
                print key "=" value
            }
        }
        END { if (invalid) exit 1 }
    ' "$SERVICE_FILE")" || return 1
    while IFS='=' read -r key value; do
        case "$key" in
            Description) description="$value" ;; User) user="$value" ;;
            Group) group="$value" ;; ExecStart) command="$value" ;;
        esac
    done <<< "$details"
    [[ "$description" == 'XMiner SHA-256 Stratum relay' && "$user" == xminer && "$group" == xminer ]] || return 1
    [[ "$command" == "$expected" || "$command" == "$expected --web-listen \${XMINER_WEB_LISTEN}" ]] || return 1
    SERVICE_KIND='legacy'
}

classify_service() {
    if owns_service; then
        SERVICE_KIND='portable'
        return 0
    fi
    detect_legacy_service
}

check_service_owner() {
    local details load_state='' fragment='' drop_ins='' key value
    SERVICE_KIND='none'
    if [[ -e "$SERVICE_FILE" || -L "$SERVICE_FILE" ]]; then
        classify_service || { error '同名服务属于其他目录或无法确认归属，已拒绝操作。'; return 1; }
    fi
    details="$(systemctl show "$SERVICE_NAME" --property=LoadState --property=FragmentPath --property=DropInPaths 2>/dev/null)" || {
        [[ "$details" == *'LoadState=not-found'* || "$details" == *'LoadState=bad-setting'* ]] || {
            error '无法读取服务信息。'; return 1;
        }
    }
    while IFS='=' read -r key value; do
        case "$key" in LoadState) load_state="$value" ;; FragmentPath) fragment="$value" ;; DropInPaths) drop_ins="$value" ;; esac
    done <<< "$details"
    [[ -n "$load_state" ]] || { error '服务信息为空。'; return 1; }
    if [[ "$load_state" != not-found ]]; then
        if [[ "$fragment" != "$SERVICE_FILE" ]] || [[ "$SERVICE_KIND" != portable && "$SERVICE_KIND" != legacy ]]; then
            error '系统已有其他位置的 XMiner 服务，已拒绝覆盖。'; return 1
        fi
    fi
    if [[ "$SERVICE_KIND" == legacy && -n "$drop_ins" ]]; then
        error '旧系统服务存在额外的 drop-in 配置，无法确认实际程序和数据目录；未操作服务。请先核对 systemctl cat xminer.service。'
        return 1
    fi
}

validate_legacy_target() {
    [[ "$SERVICE_KIND" == legacy ]] || return 0
    [[ ! -L "$SYSTEM_DATA_DIR" && -d "$SYSTEM_DATA_DIR" ]] || {
        error "旧系统安装的数据目录不可用：$SYSTEM_DATA_DIR。未创建或修改数据目录。"; return 1;
    }
    [[ -f "$SYSTEM_DATA_DIR/xminer.db" || -f "$SYSTEM_DATA_DIR/xminer.conf" ]] || {
        error "旧系统安装的配置不存在：$SYSTEM_DATA_DIR。未创建空白配置。"; return 1;
    }
    [[ ! -L "$SYSTEM_BIN" ]] && test -x "$SYSTEM_BIN" || {
        error "旧系统安装的程序不存在或不可执行：$SYSTEM_BIN。未使用上传目录的程序替代。"; return 1;
    }
    validate_binary "$SYSTEM_BIN" preserve
}

validate_binary() {
    local target="${1:-$BIN}"
    [[ -f "$target" ]] || { error "未找到 $target，请先上传本次 Linux 包。"; return 1; }
    [[ "$(uname -m)" == x86_64 ]] || { error '本次编译包适用于 Linux x86_64。'; return 1; }
    local header machine
    header="$(od -An -tx1 -N6 -- "$target" | tr -d ' \n')"
    machine="$(od -An -tx1 -j18 -N2 -- "$target" | tr -d ' \n')"
    [[ "$header" == 7f454c460201 && "$machine" == 3e00 ]] || {
        error 'xminer 不是有效的 Linux x86_64 ELF 程序。'; return 1;
    }
    if [[ "${2:-}" != preserve ]]; then
        chmod 0755 -- "$target" || { error '无法设置程序执行权限。'; return 1; }
    fi
}

verify_package_checksum() {
    local directory="$1" filename="$2" required="$3" catalog="$1/SHA256SUMS" entry expected='' actual
    if [[ ! -e "$catalog" && ! -L "$catalog" ]]; then
        [[ "$required" == 0 ]] && return 0
        error '版本化安装包缺少 SHA256SUMS，未替换程序。'; return 1
    fi
    [[ -f "$catalog" && ! -L "$catalog" ]] || { error 'SHA256SUMS 必须是安装包内的普通文件。'; return 1; }
    command -v sha256sum >/dev/null 2>&1 || { error '需要 sha256sum 校验安装包。'; return 1; }
    while IFS= read -r entry || [[ -n "$entry" ]]; do
        entry="${entry%$'\r'}"
        if [[ "${entry:66}" == "$filename" && ( "${entry:64:2}" == '  ' || "${entry:64:2}" == ' *' ) ]]; then
            [[ "${entry:0:64}" =~ ^[0-9a-fA-F]{64}$ && -z "$expected" ]] || {
                error "SHA256SUMS 中 $filename 的校验值无效或重复。"; return 1;
            }
            expected="${entry:0:64}"
        fi
    done < "$catalog"
    [[ -n "$expected" ]] || { error "SHA256SUMS 缺少 $filename 的校验值。"; return 1; }
    actual="$(sha256sum -- "$directory/$filename")" || { error '读取安装包进行校验失败。'; return 1; }
    actual="${actual:0:64}"
    [[ "${actual,,}" == "${expected,,}" ]] || { error "$filename 的 SHA256 校验失败，未替换程序。"; return 1; }
}

local_package_binary() {
    local directory="$1" requested="${2:-}" filename=xminer version='' required=0 candidate name
    local -a candidates=()
    if [[ -n "$requested" && ! "$requested" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
        error '版本号必须是两段或三段数字。'; return 1
    fi
    if [[ -e "$directory/VERSION" || -L "$directory/VERSION" ]]; then
        [[ -f "$directory/VERSION" && ! -L "$directory/VERSION" ]] || { error 'VERSION 必须是安装包内的普通文件。'; return 1; }
        version="$(cat -- "$directory/VERSION")" || return 1
        version="${version%$'\r'}"
        [[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { error 'VERSION 必须是两段或三段数字版本号。'; return 1; }
        filename="xminer-$version"
        required=1
    fi
    if [[ -n "$requested" ]]; then
        filename="xminer-$requested"
    elif [[ -z "$version" ]]; then
        for candidate in "$directory"/xminer-*; do
            name="${candidate##*/}"
            [[ "$name" =~ ^xminer-[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || continue
            [[ -e "$candidate" || -L "$candidate" ]] || continue
            candidates+=("$name")
        done
        if [[ "${#candidates[@]}" -gt 1 ]]; then
            error '同目录有多个版本，请选择菜单 3 输入要安装的版本号，或上传对应 VERSION。'; return 1
        fi
        if [[ "${#candidates[@]}" == 1 ]]; then filename="${candidates[0]}"; fi
    fi
    [[ -f "$directory/$filename" && ! -L "$directory/$filename" ]] || {
        error "未找到安装包程序 $directory/$filename，请上传完整 Linux 包。"; return 1;
    }
    verify_package_checksum "$directory" "$filename" "$required" || return 1
    if [[ "$filename" != xminer && ! -e "$directory/SHA256SUMS" ]]; then
        printf '%s提示：本地上传的 %s 没有 SHA256SUMS；将检查程序格式，但无法核对发布包校验值。%s\n' "$YELLOW" "$filename" "$RESET" >&2
    fi
    printf '%s\n' "$directory/$filename"
}

prepare_local_binary() {
    [[ ! -e "$BIN" && ! -L "$BIN" ]] || return 0
    local directory="$SCRIPT_DIR" origin temporary
    [[ -d "$directory" ]] || directory="$APP_DIR"
    origin="$(local_package_binary "$directory")" || return 1
    validate_binary "$origin" || return 1
    mkdir -p -- "$APP_DIR" || return 1
    temporary="$(mktemp "$APP_DIR/.xminer-local.XXXXXX")" || return 1
    if ! cp -p -- "$origin" "$temporary" || ! mv -- "$temporary" "$BIN"; then
        rm -f -- "$temporary"; return 1
    fi
}

find_running_process() {
    local excluded_pid="${1:-}" process pid executable executable_path executable_name process_bin="$BIN"
    [[ "$SERVICE_KIND" == legacy ]] && process_bin="$SYSTEM_BIN"
    for process in /proc/[0-9]*/exe; do
        executable="$(readlink -- "$process" 2>/dev/null)" || continue
        executable_path="${executable% (deleted)}"
        executable_name="${executable_path##*/}"
        if [[ "$executable_path" == "$process_bin" || "$executable_path" == "$BIN" ||
              ( ( "$executable_path" == "$APP_DIR/$executable_name" || "$executable_path" == "$SCRIPT_DIR/$executable_name" ) &&
                "$executable_name" =~ ^xminer-[0-9]+\.[0-9]+(\.[0-9]+)?$ ) ]]; then
            process="${process#/proc/}"
            pid="${process%/exe}"
            [[ "$pid" == "$excluded_pid" ]] || {
                printf '%s\n' "$pid"; return 0;
            }
        fi
    done
    return 1
}

check_manual_process() {
    local service_pid process_pid
    service_pid="$(systemctl show "$SERVICE_NAME" --property=MainPID --value 2>/dev/null || true)"
    if process_pid="$(find_running_process "$service_pid")"; then
        error "XMiner 已经运行（PID $process_pid，非当前 systemd 服务启动）；请先从原启动入口停止。"
        return 1
    fi
}

unit_escape() {
    local value="$1"
    value="${value//\\/\\\\}"
    value="${value//\"/\\\"}"
    value="${value//%/%%}"
    value="${value//$'\t'/\\t}"
    printf '%s' "$value"
}

register_service() {
    local directory executable data temporary legacy_directory legacy_command legacy_unquoted legacy_data_command legacy_unquoted_data command line first_install=0 in_service=0 prevent_restart=0
    mkdir -p -- "$DATA_DIR" || { error '无法创建 data 目录。'; return 1; }
    chmod 0700 -- "$DATA_DIR" || return 1
    printf '%s\n' "$APP_DIR" > "$MARKER" || { error '无法写入安装标记。'; return 1; }
    # WorkingDirectory 按完整路径解析，不采用 ExecStart 的引号/反斜杠转义。
    directory="${APP_DIR//%/%%}/"
    executable="$(unit_escape "$BIN")"
    data="$(unit_escape "$DATA_DIR")"
    data="${data//\$/\$\$}"
    command="ExecStart=\"$executable\""
    prepare_log_files || return 1
    if ! owns_service; then
        first_install=1
        temporary="$(mktemp "${SERVICE_FILE}.XXXXXX")" || return 1
        if ! cat > "$temporary" <<EOF
# XMiner portable service
# Directory: $APP_DIR
[Unit]
Description=XMiner portable server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$directory
$command
Restart=on-failure
RestartPreventExitStatus=98 99 100
RestartSec=3
TimeoutStopSec=30
KillSignal=SIGTERM
UMask=0077
LimitNOFILE=1048576
StandardOutput=append:${DATA_DIR//%/%%}/xminer.log
StandardError=append:${DATA_DIR//%/%%}/xminer.err.log

[Install]
WantedBy=multi-user.target
EOF
        then
            rm -f -- "$temporary"
            error '无法写入服务文件。'; return 1
        fi
        if ! chmod 0644 -- "$temporary" || ! mv -- "$temporary" "$SERVICE_FILE"; then
            rm -f -- "$temporary"
            error '无法登记服务文件。'; return 1
        fi
    else
        # 修复旧脚本生成的错误行，保留已有服务中的其他设置。
        legacy_directory="$(unit_escape "$APP_DIR")"
        legacy_data_command="ExecStart=\"$executable\" --data-dir \"$data\""
        legacy_unquoted_data="ExecStart=$executable --data-dir $data"
        legacy_command="ExecStart=\"${executable//\$/\$\$}\" --data-dir \"$data\" --web-listen 0.0.0.0:5999"
        legacy_unquoted="ExecStart=$executable --data-dir $data --web-listen 0.0.0.0:5999"
        grep -Fxq -- 'RestartPreventExitStatus=98 99 100' "$SERVICE_FILE" || prevent_restart=1
        if grep -Fxq -- "WorkingDirectory=\"$legacy_directory\"" "$SERVICE_FILE" || {
            grep -Fxq -- "$legacy_command" "$SERVICE_FILE" ||
            grep -Fxq -- "$command --web-listen 0.0.0.0:5999" "$SERVICE_FILE" ||
            grep -Fxq -- "$legacy_unquoted" "$SERVICE_FILE" ||
            grep -Fxq -- "$legacy_data_command" "$SERVICE_FILE" ||
            grep -Fxq -- "$legacy_unquoted_data" "$SERVICE_FILE" ||
            grep -Fq -- "$legacy_data_command --web-listen " "$SERVICE_FILE" ||
            grep -Fq -- "$legacy_unquoted_data --web-listen " "$SERVICE_FILE" ||
            grep -Fxq -- "StandardOutput=append:${APP_DIR//%/%%}/xminer.log" "$SERVICE_FILE" ||
            grep -Fxq -- "StandardError=append:${APP_DIR//%/%%}/xminer.err.log" "$SERVICE_FILE";
        } || [[ "$prevent_restart" == 1 ]]; then
            temporary="$(mktemp "${SERVICE_FILE}.XXXXXX")" || return 1
            if ! (
                while IFS= read -r line || [[ -n "$line" ]]; do
                    if [[ "$line" == \[* ]]; then
                        if [[ "$in_service" == 1 && "$prevent_restart" == 1 ]]; then
                            printf 'RestartPreventExitStatus=98 99 100\n' || exit 1
                        fi
                        in_service=0
                        [[ "$line" != '[Service]' ]] || in_service=1
                    fi
                    if [[ "$line" == "WorkingDirectory=\"$legacy_directory\"" ]]; then
                        printf 'WorkingDirectory=%s\n' "$directory" || exit 1
                    elif [[ "$line" == "$legacy_command" || "$line" == "$command --web-listen 0.0.0.0:5999" || "$line" == "$legacy_unquoted" || "$line" == "$legacy_data_command" || "$line" == "$legacy_unquoted_data" ]]; then
                        printf '%s\n' "$command" || exit 1
                    elif [[ "$line" == "$legacy_data_command --web-listen "* ]]; then
                        printf '%s%s\n' "$command" "${line#"$legacy_data_command"}" || exit 1
                    elif [[ "$line" == "$legacy_unquoted_data --web-listen "* ]]; then
                        printf '%s%s\n' "$command" "${line#"$legacy_unquoted_data"}" || exit 1
                    elif [[ "$line" == "StandardOutput=append:${APP_DIR//%/%%}/xminer.log" ]]; then
                        printf 'StandardOutput=append:%s/xminer.log\n' "${DATA_DIR//%/%%}" || exit 1
                    elif [[ "$line" == "StandardError=append:${APP_DIR//%/%%}/xminer.err.log" ]]; then
                        printf 'StandardError=append:%s/xminer.err.log\n' "${DATA_DIR//%/%%}" || exit 1
                    else
                        printf '%s\n' "$line" || exit 1
                    fi
                done < "$SERVICE_FILE"
                if [[ "$in_service" == 1 && "$prevent_restart" == 1 ]]; then
                    printf 'RestartPreventExitStatus=98 99 100\n' || exit 1
                fi
            ) > "$temporary"; then
                rm -f -- "$temporary"
                error '无法修复旧服务文件。'; return 1
            fi
            if ! chmod 0644 -- "$temporary" || ! mv -- "$temporary" "$SERVICE_FILE"; then
                rm -f -- "$temporary"
                error '无法保存修复后的服务文件。'; return 1
            fi
            info '已更新服务登记：Web 端口由程序管理，端口占用、已运行或主控连续同步失败时不反复重启。'
        fi
    fi
    prepare_existing_service || return 1
    if [[ "$first_install" == 1 ]]; then
        systemctl enable "$SERVICE_NAME" || { error '开启开机自启失败，未继续启动。'; return 1; }
    fi
}

prepare_existing_service() {
    local load_state
    systemctl daemon-reload || { error 'systemd 重载失败。'; return 1; }
    check_service_owner || return 1
    load_state="$(systemctl show "$SERVICE_NAME" --property=LoadState --value)" || {
        service_error '无法确认服务配置是否加载成功。'; return 1;
    }
    [[ "$load_state" == loaded ]] || {
        service_error "服务配置加载失败（$load_state），未继续开启自启或启动。"; return 1;
    }
}

service_error() {
    progress_finish
    systemctl status "$SERVICE_NAME" --no-pager --full >&2 || true
    printf '\n最近服务日志：\n' >&2
    journalctl -u "$SERVICE_NAME" -n 30 --no-pager -o cat >&2 || true
    if [[ "$SERVICE_KIND" == portable ]]; then
        local file
        for file in "$DATA_DIR/xminer.log" "$DATA_DIR/xminer.err.log"; do
            [[ -f "$file" && ! -L "$file" ]] && tail -n 30 -- "$file" >&2
        done
    fi
    error "$*"
}

startup_log_position() {
    STARTUP_SINCE="$(date +%s)"
    STARTUP_ERROR_OFFSET=0
    if [[ "$SERVICE_KIND" == portable && -f "$DATA_DIR/xminer.err.log" && ! -L "$DATA_DIR/xminer.err.log" ]]; then
        STARTUP_ERROR_OFFSET="$(wc -c < "$DATA_DIR/xminer.err.log")"
    fi
}

offer_port_change() {
    local answer=''
    progress_finish
    stop_owned_service || return 1
    printf '该端口被占用，XMiner 可能已经运行。是否更换端口配置并重启 XMiner？[y/N]：'
    read -r answer || answer=''
    case "$answer" in y|Y|yes|YES|1) ;; *) return 1 ;; esac
    app_command --configure web-port auto || { error '端口配置未保存，XMiner 保持停止。'; return 1; }
    startup_log_position
    systemctl start "$SERVICE_NAME" || { service_error '重启失败。'; return 1; }
    wait_running quiet-port || return 1
    info 'XMiner 已使用新端口启动。'
    show_web_port
}

probe_backend_health() {
    # 仅探测本机；绕过代理，自签名 HTTPS 证书不影响就绪检查。
    if command -v curl >/dev/null 2>&1; then
        curl --noproxy '*' -fsSk --connect-timeout 1 --max-time 2 --max-filesize 4096 -- "$1" 2>/dev/null
    elif command -v wget >/dev/null 2>&1; then
        wget --no-proxy --no-check-certificate -qO- -t1 -T2 -- "$1" 2>/dev/null
    else return 2; fi
}

check_backend_ready() {
    local output key value port='' host='' https='' protocol=http response result
    output="$(app_command --config-show 2>/dev/null)" || return 2
    while IFS='=' read -r key value; do
        case "$key" in
            WEB_PORT) port="$value" ;; WEB_LISTEN_IP) host="$value" ;; HTTPS_ENABLED) https="$value" ;;
        esac
    done <<< "$output"
    [[ "$port" =~ ^[0-9]{1,5}$ && "$https" =~ ^[01]$ && "$host" =~ ^[0-9a-fA-F:.]+$ ]] || return 2
    ((10#$port > 0 && 10#$port <= 65535)) || return 2
    # 旧系统安装可能在 unit 内另行覆盖监听地址，不能把磁盘配置当运行地址。
    if [[ "$SERVICE_KIND" == legacy ]] && grep -Eq '^ExecStart=.* --web-listen ' "$SERVICE_FILE"; then return 2; fi
    case "$host" in 0.0.0.0) host=127.0.0.1 ;; ::) host=::1 ;; esac
    [[ "$host" != *:* ]] || host="[$host]"
    [[ "$https" != 1 ]] || protocol=https
    response="$(probe_backend_health "$protocol://$host:$port/healthz")" && result=0 || result=$?
    [[ "$result" != 2 ]] || return 2
    [[ "$result" == 0 ]] || return 1
    [[ "$response" =~ \"status\"[[:space:]]*:[[:space:]]*\"ok\" &&
       "$response" =~ \"version\"[[:space:]]*:[[:space:]]*\"[^\"]+\" &&
       "$response" =~ \"instance_id\"[[:space:]]*:[[:space:]]*\"[^\"]+\" &&
       "$response" =~ \"web_port\"[[:space:]]*:[[:space:]]*${port}[[:space:]]*[,}] ]]
}

wait_running() {
    local attempt startup_error output
    STARTUP_READINESS='pending'
    for ((attempt = 0; attempt < 3; attempt++)); do
        sleep 1
        systemctl is-active --quiet "$SERVICE_NAME" || {
            if [[ "${1:-}" == offer-port || "${1:-}" == quiet-port ]]; then
                if [[ "$SERVICE_KIND" == portable && -f "$DATA_DIR/xminer.err.log" && ! -L "$DATA_DIR/xminer.err.log" ]]; then
                    output="$(tail -c "+$((STARTUP_ERROR_OFFSET + 1))" -- "$DATA_DIR/xminer.err.log" | tail -n 30)"
                else output=''; fi
                if [[ -z "$output" ]]; then
                    output="$(journalctl -u "$SERVICE_NAME" --since "@$STARTUP_SINCE" -n 30 --no-pager -o cat 2>/dev/null || true)"
                fi
                startup_error="$(printf '%s\n' "$output" | sed -n '/^Error:/p' | tail -n 1)"
                if [[ "$startup_error" == 'Error: XMiner 已经运行，数据目录正在使用' ]]; then
                    stop_owned_service || return 1
                    error 'XMiner 已经运行，请先从原启动入口停止。'
                    return 1
                fi
                if [[ "$startup_error" == 'Error: Web 端口【'*'】被占用；'* || "$startup_error" == 'Error: Web 访问端口【'*'开启失败：端口已被占用；'* ]]; then
                    if [[ "$1" == offer-port ]]; then offer_port_change; return $?; fi
                    stop_owned_service || return 1
                    error '该端口被占用，XMiner 已停止。'
                    return 1
                fi
            fi
            service_error '启动后服务未保持运行。上方是服务状态和最近日志；更多日志请执行 sudo bash install.sh logs。'
            return 1
        }
    done
    # active 只表示进程存活。主控初始化完成并取得健康响应才称为已就绪。
    local result
    for ((attempt = 0; attempt < 10; attempt++)); do
        systemctl is-active --quiet "$SERVICE_NAME" || { service_error '等待后台就绪时服务已退出。'; return 1; }
        check_backend_ready && result=0 || result=$?
        if [[ "$result" == 0 ]]; then
            systemctl is-active --quiet "$SERVICE_NAME" || { service_error '后台检查后服务已退出。'; return 1; }
            STARTUP_READINESS='ready'
            return 0
        fi
        if [[ "$result" == 2 ]]; then
            STARTUP_READINESS='unverified'
            printf '%s进程运行中，但无法完成后台健康检查（配置不可读、旧版监听覆盖或缺少 curl/wget），不能确认已就绪。%s\n' "$YELLOW" "$RESET" >&2
            return 0
        fi
        ((attempt == 9)) || sleep 1
    done
    # 初始化可以继续重试；保留进程，不因网络暂不可用回滚已安装程序或数据。
    service_error '进程仍在运行，但后台尚未就绪；可能仍在初始化，请核对日志。程序保留运行，不代表后台可访问。' || true
    return 0
}

start_app() {
    progress_update 0 5 '准备安装'
    if ! require_host || ! check_service_owner || ! validate_paths || ! check_manual_process; then
        progress_finish
        return 1
    fi
    progress_update 1 5 '系统和安装目录检查完成'
    if [[ "$SERVICE_KIND" == legacy ]]; then
        if ! validate_legacy_target; then progress_finish; return 1; fi
        progress_update 2 5 '现有程序检查完成'
        if ! prepare_existing_service; then progress_finish; return 1; fi
        printf '沿用程序：%s\n沿用数据目录：%s\n当前上传目录中的 xminer 不会自动替换系统安装。请用 logs 查看实际 Web 访问端口。\n' "$SYSTEM_BIN" "$SYSTEM_DATA_DIR"
    else
        if ! prepare_local_binary; then progress_finish; return 1; fi
        if ! validate_binary; then progress_finish; return 1; fi
        progress_update 2 5 'Linux 程序检查完成'
        if ! register_service; then progress_finish; return 1; fi
    fi
    progress_update 3 5 'systemd 服务已登记'
    if systemctl is-active --quiet "$SERVICE_NAME"; then
        startup_log_position
        wait_running || { progress_finish; return 1; }
        progress_update 5 5 '服务状态检查完成'
        progress_finish
        if [[ "$STARTUP_READINESS" == ready ]]; then info '软件已在运行，后台健康检查通过。'; fi
        [[ "${1:-}" == no-summary ]] || show_start_result
        return 0
    fi
    progress_update 4 5 '正在启动 XMiner'
    startup_log_position
    if ! systemctl start "$SERVICE_NAME"; then
        progress_finish
        service_error '启动失败。'
        return 1
    fi
    progress_update 4 5 '正在确认服务状态'
    if ! wait_running offer-port; then progress_finish; return 1; fi
    progress_update 5 5 '服务状态检查完成'
    progress_finish
    if [[ "$SERVICE_KIND" == legacy ]]; then
        info '旧系统安装的 XMiner 进程已启动。'
    else
        if [[ "$STARTUP_READINESS" == ready ]]; then info '软件已启动，后台健康检查通过。'
        else printf '%sXMiner 进程已启动，后台就绪状态尚未确认。%s\n' "$YELLOW" "$RESET"; fi
        printf '数据目录：%s\n' "$DATA_DIR"
    fi
    [[ "${1:-}" == no-summary ]] || show_start_result
    return 0
}

stop_owned_service() {
    systemctl stop "$SERVICE_NAME" || { error '停止失败，已中止后续操作。'; return 1; }
    local state
    state="$(systemctl show "$SERVICE_NAME" --property=ActiveState --value)" || return 1
    [[ "$state" == inactive || "$state" == failed ]] || {
        error '服务尚未停止，已中止后续操作。'; return 1;
    }
}

stop_app() {
    require_host && check_service_owner && validate_paths && check_manual_process || return 1
    [[ "$SERVICE_KIND" == portable || "$SERVICE_KIND" == legacy ]] || { info '当前目录尚未登记服务。'; return 0; }
    stop_owned_service || return 1
    if [[ "$SERVICE_KIND" == legacy ]]; then info '旧系统安装的 XMiner 已停止。开机自启仍保留。'; else info '软件已停止。开机自启仍保留。'; fi
}

restart_app() {
    require_host && check_service_owner && validate_paths && check_manual_process || return 1
    if [[ "$SERVICE_KIND" == legacy ]]; then
        validate_legacy_target || return 1
        prepare_existing_service || return 1
    else
        prepare_local_binary || return 1
        validate_binary || return 1
        register_service || return 1
    fi
    startup_log_position
    systemctl restart "$SERVICE_NAME" || { service_error '重启失败。'; return 1; }
    wait_running offer-port || return 1
    if [[ "$SERVICE_KIND" == legacy ]]; then
        info '旧系统安装的 XMiner 已重启。'
        printf '沿用程序：%s\n沿用数据目录：%s\n' "$SYSTEM_BIN" "$SYSTEM_DATA_DIR"
    else
        info '软件已重启。'
    fi
    show_start_result
}

uninstall_app() {
    require_host && check_service_owner && validate_paths && check_manual_process || return 1
    if [[ "$SERVICE_KIND" == legacy ]]; then
        error '检测到旧系统安装；本脚本只提供启停和日志控制，不会删除 /var/lib 或 /usr/local 下的文件。请使用原安装方式升级或卸载。'
        return 1
    fi
    [[ -f "$MARKER" ]] || owns_service || {
        error '当前目录没有本脚本的安装标记，无法确认数据归属，未删除任何文件。'; return 1;
    }
    printf '\n将删除此安装的程序、脚本以及全部端口配置、账号和历史数据：\n  %s\n  %s\n  %s\n' "$BIN" "$APP_DIR/xminer.conf" "$DATA_DIR"
    printf '同目录的其他文件会保留。系统日志由 journal 的保留策略管理。\n'
    local confirmation=''
    read -r -p '确认卸载请输入大写 YES：' confirmation || { info '已取消卸载。'; return 0; }
    [[ "$confirmation" == YES ]] || { info '已取消卸载。'; return 0; }
    check_service_owner && validate_paths && check_manual_process || return 1
    [[ "$SERVICE_KIND" != legacy ]] || { error '服务归属已变化，未删除任何文件。'; return 1; }
    if owns_service; then
        stop_owned_service || return 1
        systemctl disable "$SERVICE_NAME" || { error '关闭开机自启失败，数据未删除。'; return 1; }
        rm -- "$SERVICE_FILE" || { error '删除服务文件失败，数据未删除。'; return 1; }
        systemctl daemon-reload || { error '重载服务失败，数据未删除。'; return 1; }
    fi
    if [[ -L "$CLI_LINK" && "$(readlink -- "$CLI_LINK")" == "$APP_DIR/install.sh" ]]; then
        rm -- "$CLI_LINK" || return 1
    fi
    # 只递归删除已验证的 data，绝不对整个安装目录递归删除。
    rm -rf -- "$DATA_DIR" || { error '删除 data 失败。'; return 1; }
    local filename
    for filename in xminer install.sh 使用说明.md 构建信息.txt xminer.log xminer.err.log xminer.pid xminer.conf xminer.conf.transaction xminer.conf.pending .xminer.lock; do
        rm -f -- "$APP_DIR/$filename" || { error "删除 $filename 失败。"; return 1; }
    done
    rm -f -- "$MARKER" || return 1
    rmdir -- "$APP_DIR" 2>/dev/null || true
    info '卸载完成，本安装的程序和数据已删除。'
}

prepare_log_files() {
    local file
    for file in "$DATA_DIR/xminer.log" "$DATA_DIR/xminer.err.log"; do
        [[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || { error "日志路径不可用：$file"; return 1; }
        (umask 077; touch -- "$file") && chmod 0600 -- "$file" || return 1
    done
}

app_command() {
    if [[ "$SERVICE_KIND" == legacy ]]; then
        runuser -u xminer -- "$SYSTEM_BIN" --data-dir "$SYSTEM_DATA_DIR" "$@"
    else
        (cd -- "$APP_DIR" && "$BIN" "$@")
    fi
}

configure_app() {
    require_host && check_service_owner && validate_paths && check_manual_process || return 1
    if [[ "$SERVICE_KIND" == legacy ]]; then
        validate_legacy_target || return 1
    else
        validate_binary && register_service || return 1
    fi
    local was_running=0 state result=0
    state="$(systemctl show "$SERVICE_NAME" --property=ActiveState --value)" || return 1
    case "$state" in active|activating|reloading) was_running=1 ;; esac
    stop_owned_service || return 1
    local directory="$APP_DIR"
    [[ "$SERVICE_KIND" == legacy ]] && directory="$SYSTEM_DATA_DIR"
    if [[ ! -f "$directory/xminer.conf" && ! -f "$directory/xminer.conf.transaction" ]]; then
        app_command --configure initialize || result=1
    fi
    if [[ "$result" == 0 ]]; then app_command "$@" || result=1; fi
    if [[ "$was_running" == 1 ]]; then
        systemctl start "$SERVICE_NAME" && wait_running || result=1
    fi
    [[ "$result" == 0 ]] || { error '配置操作或服务恢复失败，请查看上方日志。'; return 1; }
    info '配置已保存；服务运行状态已恢复。'
}

set_web_port() {
    local port="${1:-}"
    [[ -n "$port" ]] || read -r -p 'Web 端口 [1–65535，auto 随机分配]：' port || return 1
    if [[ "$port" == auto ]]; then configure_app --configure web-port auto; return $?; fi
    if [[ ! "$port" =~ ^[0-9]{1,5}$ ]] || ((10#$port == 0 || 10#$port > 65535)); then
        error '请输入 1–65535 的整数或 auto。'; return 1
    fi
    configure_app --configure web-port "$((10#$port))"
}

set_https() {
    local mode="${1:-}"
    if [[ -z "$mode" ]]; then
        read -r -p 'HTTPS：1 开启 / 0 关闭：' mode || return 1
        case "$mode" in 1) mode=on ;; 0) mode=off ;; esac
    fi
    [[ "$mode" == on || "$mode" == off ]] || { error '请输入 on/off 或菜单中的 1/0。'; return 1; }
    configure_app --configure https "$mode"
}

reset_password() {
    local username="${1:-}" password='' confirmation='' result=0
    [[ -n "$username" ]] || read -r -p '账号 [root]：' username || return 1
    username="${username:-root}"
    read -r -s -p '新密码（至少8位，包含英文字母和数字）：' password || return 1
    printf '\n'
    read -r -s -p '再次输入新密码：' confirmation || { unset password; return 1; }
    printf '\n'
    [[ "$password" == "$confirmation" ]] || { unset password confirmation; error '两次密码不一致。'; return 1; }
    # Password stays in stdin and is never a process argument or logged command.
    configure_app --reset-password --username "$username" <<< "$password" || result=1
    unset password confirmation
    return "$result"
}

reset_admin_login() {
    local confirmation
    printf '将恢复 root/root、清除二步验证及安全访问地址；端口、钱包和抽水配置保留。\n'
    read -r -p '确认重置后台登录？输入 yes：' confirmation || return 1
    [[ "$confirmation" == yes ]] || { info '已取消。'; return 0; }
    configure_app --reset-admin-login
}

instance_backup() {
    local destination="${1:-}"
    [[ -n "$destination" ]] || read -r -p '备份到新目录（输入完整路径，目录不能已存在）：' destination || return 1
    [[ "$destination" == /* ]] || { error '请使用完整绝对路径。'; return 1; }
    configure_app --backup "$destination"
}

instance_restore() {
    local source="${1:-}" confirmation
    [[ -n "$source" ]] || read -r -p '整套备份目录（完整路径）：' source || return 1
    [[ "$source" == /* ]] || { error '请使用完整绝对路径。'; return 1; }
    require_host && check_service_owner && validate_paths && check_manual_process || return 1
    # Validate the complete set before stopping the working service.
    app_command --verify-backup "$source" || { error '备份不完整或校验未通过，当前数据未替换。'; return 1; }
    printf '整套恢复会替换当前端口、钱包、登录、二步与历史资料。\n'
    read -r -p '确认恢复？输入 yes：' confirmation || return 1
    [[ "$confirmation" == yes ]] || { info '已取消。'; return 0; }
    configure_app --restore "$source"
}

reset_management_access() {
    local confirmation
    read -r -p '仅清除后台管理 IP 白名单，业务规则保留。输入 yes 确认：' confirmation || return 1
    [[ "$confirmation" == yes ]] || { info '已取消。'; return 0; }
    configure_app --reset-management-access
}

set_autostart() {
    local mode="$1"
    require_host && check_service_owner && validate_paths || return 1
    if [[ "$SERVICE_KIND" == none ]]; then validate_binary && register_service || return 1; fi
    if [[ "$mode" == on ]]; then systemctl enable "$SERVICE_NAME" || return 1; info '开机自启已开启。'
    else systemctl disable "$SERVICE_NAME" || return 1; info '开机自启已关闭。'; fi
}

show_web_port() {
    require_host && check_service_owner && validate_paths || return 1
    if [[ "$SERVICE_KIND" == legacy ]]; then validate_legacy_target || return 1
    else validate_binary || return 1; fi
    app_command --config-show
}

backend_host() {
    local address=''
    if command -v curl >/dev/null 2>&1; then
        address="$(curl -4fsS --connect-timeout 2 --max-time 3 https://ipv4.icanhazip.com 2>/dev/null || true)"
    elif command -v wget >/dev/null 2>&1; then
        address="$(wget -qO- -t1 -T3 https://ipv4.icanhazip.com 2>/dev/null || true)"
    fi
    if [[ ! "$address" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        address=''
        if command -v ip >/dev/null 2>&1; then
            address="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="src") {print $(i+1); exit}}')"
        fi
        if [[ -z "$address" ]] && command -v hostname >/dev/null 2>&1; then
            address="$(hostname -I 2>/dev/null | awk '{print $1}')"
        fi
    fi
    [[ "$address" =~ ^[0-9a-fA-F:.]+$ && "$address" != 0.0.0.0 && "$address" != :: ]] || return 1
    printf '%s' "$address"
}

show_start_result() {
    local version output key value port='' listen_ip='' web='' https='' route='' host='' url='' protocol=http autostart='未开启' protection='由现有服务配置管理'
    version="$(app_command --version 2>/dev/null)" || version='版本读取失败'
    # --config-show 只返回后台访问设置，不读取或回显账号、密码及数据库。
    output="$(app_command --config-show 2>/dev/null)" || output=''
    while IFS='=' read -r key value; do
        case "$key" in
            WEB_PORT) port="$value" ;; WEB_LISTEN_IP) listen_ip="$value" ;;
            WEB_ENABLED) web="$value" ;; HTTPS_ENABLED) https="$value" ;; SAFE_ROUTE) route="$value" ;;
        esac
    done <<< "$output"
    if [[ "$web" == 1 && "$https" =~ ^[01]$ && "$port" =~ ^[0-9]{1,5}$ ]] && ((10#$port > 0 && 10#$port <= 65535)); then
        [[ "$https" != 1 ]] || protocol=https
        if [[ "$listen_ip" == 0.0.0.0 || "$listen_ip" == :: ]]; then
            host="$(backend_host)" || host=''
        elif [[ "$listen_ip" =~ ^[0-9a-fA-F:.]+$ ]]; then
            host="$listen_ip"
        fi
        if [[ -n "$host" ]]; then
            [[ "$host" != *:* ]] || host="[$host]"
            url="$protocol://$host:$port/"
            route="${route#/}"
            [[ -z "$route" ]] || url+="${route%/}/"
        fi
    fi
    systemctl is-enabled --quiet "$SERVICE_NAME" && autostart='已开启'
    if [[ "$SERVICE_KIND" == portable ]] && grep -Fxq 'Restart=on-failure' "$SERVICE_FILE"; then
        protection='异常退出自动拉起（端口冲突等明确停机原因除外）'
    fi
    if [[ "$STARTUP_READINESS" == ready ]]; then
        if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then printf '\033[2J\033[H'; fi
        printf '\n  %s%s✓ XMiner 已就绪（本机健康检查通过）%s\n' "$BOLD" "$GREEN" "$RESET"
    else
        printf '\n  %s%s! XMiner 后台尚未确认就绪%s\n' "$BOLD" "$YELLOW" "$RESET"
        printf '  进程存活不代表后台可访问；请运行 bash install.sh logs 查看初始化或错误日志。\n'
    fi
    printf '  %s%s%s\n\n' "$BLUE" "$version" "$RESET"
    if [[ -n "$url" ]]; then
        if [[ "$STARTUP_READINESS" == ready ]]; then printf '  后台地址    %s%s%s\n' "$GREEN" "$url" "$RESET"
        else printf '  配置地址    %s%s%s（尚未验证可访问）\n' "$YELLOW" "$url" "$RESET"; fi
    elif [[ "$web" == 0 ]]; then
        printf '  后台访问    %sWeb 页面已关闭，可用菜单 12 开启。%s\n' "$YELLOW" "$RESET"
    else
        printf '  后台地址    %s暂未取得完整地址，请运行 bash install.sh show-port 核对。%s\n' "$YELLOW" "$RESET"
    fi
    printf '  默认账号    %sroot%s\n  默认密码    %sroot%s\n' "$BLUE" "$RESET" "$BLUE" "$RESET"
    printf '  %s以上为出厂默认值；已修改时请使用你自己的账号和密码。%s\n' "$DIM" "$RESET"
    printf '\n  开机启动    %s\n  进程保护    %s\n' "$autostart" "$protection"
    printf '\n  %s访问提示%s\n' "$BOLD" "$RESET"
    printf '  · 请在云服务商安全组放行后台端口。\n'
    printf '  · 使用默认账号密码时，请登录后台后修改。\n'
    if [[ -n "$url" ]]; then
        printf '  · 当前使用 %s；切换协议请重新运行脚本选择 10。\n' "${protocol^^}"
    fi
    if [[ "${1:-}" == installed ]]; then
        printf '  · 系统连接数及网络设置已应用，请在方便时重启服务器使其完全生效。\n'
    fi
    printf '\n'
}

show_logs() {
    local kind="${1:-service}"
    require_host && check_service_owner || return 1
    [[ "$SERVICE_KIND" == portable || "$SERVICE_KIND" == legacy ]] || { error '尚未登记服务。'; return 1; }
    case "$kind" in
        service) journalctl -u "$SERVICE_NAME" -n 100 --no-pager ;;
        runtime)
            if [[ "$SERVICE_KIND" == portable && -s "$DATA_DIR/xminer.log" && ! -L "$DATA_DIR/xminer.log" ]]; then tail -n 100 -- "$DATA_DIR/xminer.log"
            else journalctl -u "$SERVICE_NAME" -n 100 --no-pager -o cat; fi ;;
        error)
            if [[ "$SERVICE_KIND" == portable && -s "$DATA_DIR/xminer.err.log" && ! -L "$DATA_DIR/xminer.err.log" ]]; then tail -n 100 -- "$DATA_DIR/xminer.err.log"
            else journalctl -u "$SERVICE_NAME" -n 100 --no-pager -o cat | awk '/WARN|ERROR|Error:|错误|failed/'; fi ;;
    esac
}

clear_logs() {
    require_host && check_service_owner && validate_paths || return 1
    [[ "$SERVICE_KIND" != legacy ]] || { info '旧系统安装使用 journal；服务日志由系统保留策略管理。'; return 0; }
    prepare_log_files || return 1
    truncate -s 0 -- "$DATA_DIR/xminer.log" "$DATA_DIR/xminer.err.log" || return 1
    info '本安装运行日志和错误日志已清空；systemd journal 保留。'
}

disable_firewall() {
    info '关闭主机防火墙；云服务商安全组需在控制台配置。'
    local found=0
    if command -v ufw >/dev/null 2>&1; then
        ufw disable || { error '关闭 UFW 失败。'; return 1; }
        found=1
    fi
    if systemctl cat firewalld.service >/dev/null 2>&1; then
        if ! systemctl stop firewalld.service || ! systemctl disable firewalld.service; then
            error '关闭 firewalld 失败。'; return 1
        fi
        found=1
    fi
    [[ "$found" == 1 ]] || info '未检测到 UFW 或 firewalld，无需关闭。'
    return 0
}

optimize_network() {
    require_host && check_service_owner && validate_paths || return 1
    command -v sysctl >/dev/null 2>&1 || { error '未找到 sysctl，无法设置全局网络参数。'; return 1; }
    [[ ! -L "$SYSCTL_FILE" && ! -L "$LIMITS_FILE" ]] || { error '系统参数文件不能是符号链接。'; return 1; }
    info '修改系统连接数限制，应用全局网络与文件描述符优化。'
    local temporary key value count=0 skipped=0 available
    temporary="$(mktemp "${SYSCTL_FILE}.XXXXXX")" || return 1
    printf '# XMiner network optimization\n' > "$temporary" || { rm -f -- "$temporary"; return 1; }
    while IFS='=' read -r key value; do
        if [[ "$key" == net.ipv4.tcp_congestion_control ]]; then
            available="$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)"
            [[ " $available " == *' bbr '* ]] || { skipped=$((skipped + 1)); continue; }
        fi
        if sysctl -w "$key=$value" >/dev/null 2>&1; then
            printf '%s = %s\n' "$key" "$value" >> "$temporary" || { rm -f -- "$temporary"; return 1; }
            count=$((count + 1))
        else skipped=$((skipped + 1)); fi
    done <<'EOF'
fs.file-max=1048576
fs.inotify.max_user_instances=8192
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
net.ipv4.tcp_fastopen=3
net.ipv4.tcp_fastopen_blackhole_timeout_sec=0
net.ipv4.tcp_fin_timeout=15
net.ipv4.tcp_max_orphans=262144
net.ipv4.tcp_tw_reuse=1
net.ipv4.tcp_max_tw_buckets=2000000
net.ipv4.tcp_max_syn_backlog=65535
net.ipv4.tcp_slow_start_after_idle=0
net.ipv4.tcp_no_metrics_save=1
net.ipv4.tcp_mtu_probing=1
net.ipv4.tcp_notsent_lowat=16384
net.ipv4.tcp_syn_retries=3
net.ipv4.tcp_synack_retries=3
net.ipv4.tcp_keepalive_time=600
net.ipv4.tcp_keepalive_intvl=30
net.ipv4.tcp_keepalive_probes=3
net.ipv4.ip_local_port_range=10000 65535
net.ipv4.tcp_rmem=4096 87380 16777216
net.ipv4.tcp_wmem=4096 65536 16777216
net.core.somaxconn=65535
net.core.rmem_max=16777216
net.core.wmem_max=16777216
net.core.rmem_default=2097152
net.core.wmem_default=2097152
net.core.netdev_max_backlog=50000
net.core.netdev_budget=600
vm.swappiness=10
vm.dirty_ratio=10
vm.dirty_background_ratio=5
EOF
    if ! chmod 0644 -- "$temporary" || ! mv -- "$temporary" "$SYSCTL_FILE"; then rm -f -- "$temporary"; return 1; fi
    printf '* soft nofile 1048576\n* hard nofile 1048576\nroot soft nofile 1048576\nroot hard nofile 1048576\n' > "$LIMITS_FILE" || return 1
    chmod 0644 -- "$LIMITS_FILE" || return 1
    if [[ "${1:-}" != host-only ]]; then apply_service_limit || return 1; fi
    printf '全局网络与文件描述符优化已完成。（%s sysctl，跳过 %s 项）\n' "$count" "$skipped"
    printf '%s请在方便时重启服务器，让所有配置完全生效；脚本不会自动重启。%s\n' "$YELLOW" "$RESET"
}

apply_service_limit() {
    local temporary
    if [[ "$SERVICE_KIND" == portable || "$SERVICE_KIND" == legacy ]] && ! grep -Fxq 'LimitNOFILE=1048576' "$SERVICE_FILE"; then
        temporary="$(mktemp "${SERVICE_FILE}.XXXXXX")" || return 1
        if ! awk '/^\[Service\]$/ { print; print "LimitNOFILE=1048576"; next } !/^LimitNOFILE=/' "$SERVICE_FILE" > "$temporary" ||
            ! chmod 0644 -- "$temporary" || ! mv -- "$temporary" "$SERVICE_FILE"; then rm -f -- "$temporary"; return 1; fi
        systemctl daemon-reload || return 1
    fi
    return 0
}

persist_management_script() {
    [[ "$SCRIPT_PATH" == "$APP_DIR/install.sh" ]] && return 0
    [[ ! -L "$APP_DIR/install.sh" ]] || { error '目标安装脚本不能是符号链接。'; return 1; }
    local temporary
    temporary="$(mktemp "$APP_DIR/.install.sh.XXXXXX")" || return 1
    if [[ -f "$SCRIPT_PATH" ]]; then
        cp -- "$SCRIPT_PATH" "$temporary" || { rm -f -- "$temporary"; return 1; }
    elif command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 15 --max-time 60 -o "$temporary" -- "$MANAGEMENT_SCRIPT_URL" || {
            rm -f -- "$temporary"; error '无法保存服务器管理脚本。'; return 1;
        }
    elif command -v wget >/dev/null 2>&1; then
        wget --no-verbose --timeout=30 --tries=2 -O "$temporary" -- "$MANAGEMENT_SCRIPT_URL" || {
            rm -f -- "$temporary"; error '无法保存服务器管理脚本。'; return 1;
        }
    else
        rm -f -- "$temporary"; error '需要 curl 或 wget 才能保存服务器管理脚本。'; return 1
    fi
    if ! bash -n "$temporary" || ! chmod 0755 -- "$temporary" || ! mv -f -- "$temporary" "$APP_DIR/install.sh"; then
        rm -f -- "$temporary"; error '服务器管理脚本检查或保存失败。'; return 1
    fi
}

prepare_install_environment() {
    [[ ! -L "$APP_DIR" ]] || { error '安装目录不能是符号链接。'; return 1; }
    info "开始创建安装目录：$APP_DIR"
    mkdir -p -- "$APP_DIR" || { error '创建安装目录失败。'; return 1; }
    # 进程替换入口位于 /dev/fd，不能直接复制；从固定发布地址保存可重复使用的菜单脚本。
    persist_management_script || return 1
    disable_firewall || return 1
    optimize_network host-only
}

read_latest_version() {
    local profile="${1:-install}" temporary value result=0 connect_timeout=15 max_time=60 wget_timeout=30 wget_tries=2
    if [[ "$profile" == menu ]]; then
        connect_timeout=2 max_time=5 wget_timeout=2 wget_tries=1
    fi
    LATEST_VERSION=''
    temporary="$(mktemp "${TMPDIR:-/tmp}/xminer-version.XXXXXX")" || return 1
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout "$connect_timeout" --max-time "$max_time" -o "$temporary" -- "$LATEST_VERSION_URL" || result=1
    elif command -v wget >/dev/null 2>&1; then
        wget --no-verbose --timeout="$wget_timeout" --tries="$wget_tries" -O "$temporary" -- "$LATEST_VERSION_URL" || result=1
    else
        error '需要 curl 或 wget 才能读取最新版号。'; result=1
    fi
    if [[ "$result" != 0 ]]; then
        rm -f -- "$temporary"
        error "无法读取 GitHub Linux/ 程序列表：$LATEST_VERSION_URL。请检查网络、仓库访问权限或 GitHub API 限流。"; return 1
    fi
    # GitHub's directory response may be compact or formatted JSON. Read complete
    # string tokens so escaped quotes in unrelated fields cannot become keys.
    value="$(awk '
        function newer(a, b, x, y, i) {
            split(a, x, "."); split(b, y, ".")
            for (i = 1; i <= 2; i++) {
                if (length(x[i]) != length(y[i])) return length(x[i]) > length(y[i])
                if (("v" x[i]) != ("v" y[i])) return ("v" x[i]) > ("v" y[i])
            }
            return 0
        }
        BEGIN { RS = "\001" }
        {
            text = $0
            while (length(text)) {
                sub(/^[[:space:]]+/, "", text)
                if (!length(text)) break
                token = substr(text, 1, 1)
                if (token == "\"") {
                    if (!match(text, /^"([^"\\]|\\.)*"/)) exit 1
                    token = substr(text, 1, RLENGTH)
                }
                text = substr(text, length(token) + 1)
                if (!started) {
                    if (token != "[") exit 1
                    started = 1; depth = 1; continue
                }
                if (closed) exit 1
                if (token == "{" || token == "[") {
                    depth++
                    if (depth == 2 && token == "{") { kind = ""; url = ""; key = "" }
                } else if (token == "}" || token == "]") {
                    if (depth == 2 && token == "}" && kind == "\"file\"") {
                        prefix = "\"https://raw.githubusercontent.com/0xMartinX/XMinerProxy/main/Linux/xminer-"
                        if (index(url, prefix) == 1) {
                            version = substr(url, length(prefix) + 1, length(url) - length(prefix) - 1)
                            if (version ~ /^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/ &&
                                (latest == "" || newer(version, latest))) latest = version
                        }
                    }
                    depth--
                    if (depth == 0) { if (token != "]") exit 1; closed = 1 }
                } else if (depth == 2) {
                    if (token == ":") field = key
                    else if (token == ",") { field = ""; key = "" }
                    else if (substr(token, 1, 1) == "\"") {
                        if (field == "\"type\"") kind = token
                        else if (field == "\"download_url\"") url = token
                        key = token; field = ""
                    }
                }
            }
        }
        END { if (!closed || latest == "") exit 1; print latest }
    ' "$temporary")" || result=1
    rm -f -- "$temporary"
    [[ "$result" == 0 && "$value" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || {
        error 'GitHub Linux/ 列表无效或没有可安装的 xminer-两段版本号 程序（例如 xminer-2.12）。'; return 1;
    }
    LATEST_VERSION="$value"
    info "GitHub 最新版本：$LATEST_VERSION"
}

binary_product_version() {
    local output version
    output="$("$1" --version 2>/dev/null)" || return 1
    output="${output%$'\r'}"
    [[ "$output" =~ ^XMiner[[:space:]]+([0-9]+\.[0-9]+)$ ]] || return 1
    version="${BASH_REMATCH[1]}"
    [[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || return 1
    printf '%s\n' "$version"
}

download_release_app() {
    local action="$1" requested="${2:-}" version url temporary result=0 reported_version
    require_host && check_service_owner && validate_paths && check_manual_process || return 1
    [[ "$SERVICE_KIND" != legacy ]] || { error '检测到未发布的旧系统安装；请先核对其程序与数据目录。'; return 1; }
    if [[ "$action" == 安装指定版本 ]]; then
        [[ -n "$requested" ]] || read -r -p '版本号（例如 2.12）：' requested || return 1
        [[ "$requested" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || { error '版本号必须是 X.XX 格式，例如 2.12。'; return 1; }
        version="$requested"
    fi
    [[ "$VERSION_URL_TEMPLATE" == *'{version}'* ]] || { error '版本下载地址缺少 {version}。'; return 1; }

    # Stop before download, but read the version before changing host settings.
    if [[ "$SERVICE_KIND" == portable ]]; then stop_owned_service || return 1; fi
    if [[ -z "${version:-}" ]]; then
        read_latest_version || {
            error '无法确定最新版；未修改防火墙或系统参数。已停止的服务保持停止；原程序、配置和 data/ 均保留。'; return 1;
        }
        version="$LATEST_VERSION"
    fi
    url="${VERSION_URL_TEMPLATE//\{version\}/$version}"
    prepare_install_environment || {
        error '准备安装环境失败；当前服务保持停止，未替换原程序、配置或 data/。'; return 1;
    }
    temporary="$(mktemp "$APP_DIR/.xminer-download.XXXXXX")" || {
        error '无法创建下载临时文件；当前服务保持停止，原程序、配置和 data/ 均保留。'; return 1;
    }
    info "开始下载 XMiner $version…"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 15 --max-time 600 -o "$temporary" -- "$url" || result=1
    elif command -v wget >/dev/null 2>&1; then
        wget --no-verbose --timeout=30 --tries=2 -O "$temporary" -- "$url" || result=1
    else
        error '需要 curl 或 wget。'; result=1
    fi
    if [[ "$result" != 0 ]]; then
        rm -f -- "$temporary"
        error '程序下载失败。已停止的服务保持停止，原程序、配置和 data/ 均保留。'; return 1
    fi
    if ! validate_binary "$temporary"; then
        rm -f -- "$temporary"
        error '下载内容不是可运行的 Linux x86_64 程序；旧程序仍在，服务保持停止。'; return 1
    fi
    reported_version="$(binary_product_version "$temporary")" || reported_version=''
    if [[ "$reported_version" != "$version" ]]; then
        rm -f -- "$temporary"
        error "程序版本不匹配：请求 $version，文件报告 ${reported_version:-无有效版本}；旧程序仍在，服务保持停止。"; return 1
    fi

    if ! mv -f -- "$temporary" "$BIN"; then
        rm -f -- "$temporary"
        error '替换程序失败；原程序保留，服务保持停止。'; return 1
    fi
    info "已替换程序为 XMiner $version；未删除配置或 data/。"
    if ! app_command --configure initialize || ! register_service || ! systemctl enable "$SERVICE_NAME"; then
        error '新程序已替换，但初始化或服务登记失败；不会自动恢复旧程序，请检查服务日志。'; return 1
    fi
    startup_log_position
    if ! systemctl start "$SERVICE_NAME"; then
        service_error '新程序已替换，但启动失败；不会自动恢复旧程序。'
        return 1
    fi
    if ! wait_running offer-port; then
        error '新程序已替换，但未能确认服务正常启动；不会自动恢复旧程序。'
        return 1
    fi
    info "$action 完成：已启用开机自启并启动 XMiner。"
    show_start_result installed
}

download_app() {
    local action="$1" url="$2" version="${3:-}"
    if [[ -z "$url" ]]; then
        printf '%s%s：下载地址暂未配置。此入口暂不可用。%s\n' "$YELLOW" "$action" "$RESET"
        return 0
    fi
    require_host && check_service_owner && validate_paths && check_manual_process || return 1
    [[ "$SERVICE_KIND" != legacy ]] || { error '旧系统安装请按原部署方式更新，未覆盖系统程序。'; return 1; }
    if [[ "$action" == 安装指定版本 ]]; then
        [[ -n "$version" ]] || read -r -p '版本号：' version || return 1
        [[ "$version" =~ ^[a-zA-Z0-9._-]+$ && "$url" == *'{version}'* ]] || { error '版本或地址模板无效，模板须包含 {version}。'; return 1; }
        url="${url//\{version\}/$version}"
    fi
    info "开始${action} XMiner。"
    prepare_install_environment || return 1
    local temporary result=0
    temporary="$(mktemp "$APP_DIR/.xminer-download.XXXXXX")" || return 1
    info '开始下载程序…'
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 15 --max-time 600 -o "$temporary" -- "$url" || result=1
    elif command -v wget >/dev/null 2>&1; then
        wget --no-verbose --timeout=30 --tries=2 -O "$temporary" -- "$url" || result=1
    else
        error '需要 curl 或 wget。'; result=1
    fi
    if [[ "$result" != 0 ]] || ! validate_binary "$temporary" || ! "$temporary" --version; then
        rm -f -- "$temporary"; error '下载或程序检查失败，当前程序和服务保留。'; return 1
    fi
    info '下载完成，Linux 程序检查通过。'
    publish_app "$action" "$temporary"
}

publish_app() {
    local action="$1" temporary="$2" backup state was_running=0 was_enabled=0 result=0 had_bin=0 had_data=0 had_unit=0 had_marker=0
    if [[ "$SERVICE_KIND" == portable ]]; then
        state="$(systemctl show "$SERVICE_NAME" --property=ActiveState --value)" || { rm -f -- "$temporary"; return 1; }
        case "$state" in active|activating|reloading) was_running=1 ;; esac
        if systemctl is-enabled --quiet "$SERVICE_NAME"; then was_enabled=1; fi
    fi
    backup="$(mktemp -d "$APP_DIR/.xminer-rollback.XXXXXX")" || { rm -f -- "$temporary"; return 1; }
    chmod 0700 -- "$backup" || { rm -f -- "$temporary"; rmdir -- "$backup"; return 1; }
    if [[ "$SERVICE_KIND" == portable ]]; then stop_owned_service || { rm -f -- "$temporary"; rmdir -- "$backup"; return 1; }; fi
    [[ ! -e "$BIN" ]] || { had_bin=1; cp -p -- "$BIN" "$backup/xminer" || result=1; }
    [[ ! -d "$DATA_DIR" ]] || { had_data=1; cp -a -- "$DATA_DIR" "$backup/data" || result=1; }
    [[ ! -f "$SERVICE_FILE" ]] || { had_unit=1; cp -p -- "$SERVICE_FILE" "$backup/service" || result=1; }
    local config_file
    for config_file in xminer.conf xminer.auth xminer.conf.transaction xminer.conf.pending xminer.auth.reset xminer.restore.pending; do
        [[ ! -e "$APP_DIR/$config_file" ]] || cp -p -- "$APP_DIR/$config_file" "$backup/$config_file" || result=1
    done
    [[ ! -f "$MARKER" ]] || { had_marker=1; cp -p -- "$MARKER" "$backup/marker" || result=1; }
    if [[ "$result" != 0 ]]; then
        rm -f -- "$temporary"
        rm -rf -- "$backup"
        if [[ "$was_running" == 1 ]]; then systemctl start "$SERVICE_NAME" && wait_running || return 1; fi
        error '备份失败，原程序和数据未替换。'; return 1
    fi
    if [[ "$result" == 0 ]]; then
        mv -- "$temporary" "$BIN" || result=1
        if [[ "$result" == 0 ]]; then apply_service_limit || result=1; fi
        if [[ "$result" == 0 ]]; then
            # Open and migrate the complete instance before claiming an update
            # succeeded, including when it was deliberately stopped.
            app_command --configure initialize || result=1
        fi
        if [[ "$result" == 0 ]]; then
            if [[ "$had_unit" == 0 || "$was_running" == 1 ]]; then start_app no-summary || result=1
            else register_service || result=1; fi
        fi
        if [[ "$result" == 0 ]]; then
            if [[ "$had_unit" == 0 || "$was_enabled" == 1 ]]; then systemctl enable "$SERVICE_NAME" || result=1
            else systemctl disable "$SERVICE_NAME" || result=1; fi
        fi
    fi
    if [[ "$result" != 0 ]]; then
        check_service_owner || return 1
        if [[ "$SERVICE_KIND" == portable ]] && ! stop_owned_service; then error "无法停下失败服务，回滚文件保留在 $backup"; return 1; fi
        if [[ "$had_bin" == 1 ]]; then cp -p -- "$backup/xminer" "$BIN" || return 1; else rm -f -- "$BIN" || return 1; fi
        if [[ "$had_data" == 1 ]]; then
            # DATA_DIR has already been checked as this installation's directory.
            rm -rf -- "$DATA_DIR" && cp -a -- "$backup/data" "$DATA_DIR" || return 1
        else rm -rf -- "$DATA_DIR" || return 1; fi
        for config_file in xminer.conf xminer.auth xminer.conf.transaction xminer.conf.pending xminer.auth.reset xminer.restore.pending; do
            if [[ -f "$backup/$config_file" ]]; then cp -p -- "$backup/$config_file" "$APP_DIR/$config_file" || return 1
            else rm -f -- "$APP_DIR/$config_file" || return 1; fi
        done
        if [[ "$had_unit" == 1 ]]; then cp -p -- "$backup/service" "$SERVICE_FILE" || return 1
        elif [[ "$SERVICE_KIND" == portable ]]; then
            systemctl disable "$SERVICE_NAME" || return 1
            rm -f -- "$SERVICE_FILE" || return 1
        fi
        if [[ "$had_marker" == 1 ]]; then cp -p -- "$backup/marker" "$MARKER" || return 1; else rm -f -- "$MARKER" || return 1; fi
        systemctl daemon-reload || return 1
        if [[ "$had_unit" == 1 ]]; then
            if [[ "$was_enabled" == 1 ]]; then systemctl enable "$SERVICE_NAME" || return 1
            else systemctl disable "$SERVICE_NAME" || return 1; fi
        fi
        if [[ "$was_running" == 1 ]]; then systemctl start "$SERVICE_NAME" && wait_running || return 1; fi
        error '安装或更新失败，原程序和数据已恢复。'
    else
        info "$action 完成；原配置、登录资料、密钥和程序快照保留在：$backup"
        printf '快照含私密资料，请只由服务器管理员保管；不是供网页公开下载的文件。\n'
    fi
    rm -f -- "$temporary"
    if [[ "$result" != 0 ]]; then rm -rf -- "$backup"; fi
    if [[ "$result" == 0 ]]; then
        if [[ "$had_unit" == 0 || "$was_running" == 1 ]]; then show_start_result installed
        else info '程序已更新，保持停止状态；开机自启设置沿用更新前状态。'; fi
    fi
    return "$result"
}

install_app() {
    local action="${1:-安装}" requested="${2:-}" url="$INSTALL_URL"
    if [[ -n "$LATEST_VERSION_URL" ]]; then
        case "$action" in
            安装指定版本)
                if [[ -z "$requested" ]]; then read -r -p '版本号（例如 2.12）：' requested || return 1; fi
                [[ "$requested" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || { error '版本号必须是 X.XX 格式，例如 2.12。'; return 1; }
                ;;
            安装|更新) ;;
            *) error '未知安装操作。'; return 2 ;;
        esac
        download_release_app "$action" "$requested"
        return $?
    fi
    case "$action" in 更新) url="$UPDATE_URL" ;; 安装指定版本) url="$VERSION_URL_TEMPLATE" ;; esac
    if [[ -n "$url" ]]; then
        download_app "$action" "$url" "$requested"
    else
        if [[ "$action" == 安装指定版本 ]]; then
            if [[ -z "$requested" ]]; then read -r -p '版本号（例如 2.12）：' requested || return 1; fi
            [[ "$requested" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { error '版本号必须是两段或三段数字。'; return 1; }
        fi
        require_host && check_service_owner && validate_paths && check_manual_process || return 1
        [[ "$SERVICE_KIND" != legacy ]] || { error '旧系统安装请按原部署方式更新，未覆盖系统程序。'; return 1; }
        local package_dir="$APP_DIR" origin state temporary
        if [[ -e "$SCRIPT_DIR/VERSION" || -L "$SCRIPT_DIR/VERSION" || ( "$SCRIPT_DIR" != "$APP_DIR" && ( ! -f "$BIN" || -f "$SCRIPT_DIR/xminer" ) ) ]] ||
            compgen -G "$SCRIPT_DIR/xminer-[0-9]*" >/dev/null; then
            package_dir="$SCRIPT_DIR"
        fi
        origin="$(local_package_binary "$package_dir" "$requested")" || return 1
        validate_binary "$origin" || return 1
        if [[ "$action" == 更新 && "$origin" == "$BIN" ]]; then
            error '未配置在线更新源，也没有新的本地版本包。请上传 xminer-版本号 后再选 2。'; return 1
        fi
        if [[ "$action" == 安装 && "$origin" != "$BIN" && "$SERVICE_KIND" == portable ]]; then
            state="$(systemctl show "$SERVICE_NAME" --property=ActiveState --value)" || return 1
            case "$state" in
                active|activating|reloading|deactivating)
                    error '本地包将替换已安装程序，请先执行 sudo bash install.sh stop，再安装。'; return 1 ;;
            esac
        fi
        info '开始安装 XMiner 本地包。'
        prepare_install_environment || return 1
        if [[ "$origin" != "$BIN" ]]; then
            temporary="$(mktemp "$APP_DIR/.xminer-local.XXXXXX")" || return 1
            if ! cp -p -- "$origin" "$temporary"; then rm -f -- "$temporary"; return 1; fi
            publish_app "$action" "$temporary"
            return $?
        fi
        apply_service_limit || return 1
        info '本地程序检查完成，无需下载。登记服务并设置开机启动…'
        start_app no-summary || return 1
        if ! systemctl is-enabled --quiet "$SERVICE_NAME"; then
            systemctl enable "$SERVICE_NAME" || { error '设置开机启动失败。'; return 1; }
        fi
        show_start_result installed
    fi
}

show_status() {
    local label='未启动' color="$RED" autostart='未开启' load_state process_pid='' service_pid='' service_notice='' version_suffix='' current_version
    SERVICE_KIND='none'
    if command -v systemctl >/dev/null 2>&1; then
        if check_service_owner >/dev/null 2>&1; then
            if [[ "$SERVICE_KIND" == portable || "$SERVICE_KIND" == legacy ]]; then
                load_state="$(systemctl show "$SERVICE_NAME" --property=LoadState --value 2>/dev/null || true)"
                service_pid="$(systemctl show "$SERVICE_NAME" --property=MainPID --value 2>/dev/null || true)"
                if [[ "$load_state" == bad-setting || "$load_state" == error ]]; then label='配置错误'
                elif systemctl is-active --quiet "$SERVICE_NAME"; then label='运行中'; color="$GREEN"; process_pid="$service_pid"
                elif systemctl is-failed --quiet "$SERVICE_NAME"; then label='异常'; fi
                if systemctl is-enabled --quiet "$SERVICE_NAME"; then autostart='已开启'; fi
            fi
        else
            label='服务归属或配置异常'; autostart='无法确认'
        fi
    elif [[ -e "$SERVICE_FILE" || -L "$SERVICE_FILE" ]]; then
        label='无法读取服务状态'; autostart='无法确认'
    fi
    if [[ "$label" != 运行中 ]] && process_pid="$(find_running_process)"; then
        [[ "$label" == 未启动 ]] || service_notice="$label"
        label='运行中'; color="$GREEN"
    fi
    if [[ "$label" == 运行中 ]]; then
        if [[ ! "$process_pid" =~ ^[1-9][0-9]*$ ]]; then process_pid="$(find_running_process)" || process_pid=''; fi
        current_version='未知'
        if [[ "$process_pid" =~ ^[1-9][0-9]*$ ]]; then
            current_version="$(binary_product_version "/proc/$process_pid/exe" 2>/dev/null)" || current_version='未知'
        fi
        version_suffix="${RESET}${WHITE}[当前版本：${current_version}]"
    fi
    printf '  服务状态  %s● %s%s%s    开机自启  %s\n' "$color" "$label" "$version_suffix" "$RESET" "$autostart"
    if [[ -n "$process_pid" && "$process_pid" != "$service_pid" ]]; then
        printf '  %s运行方式：手动或其他入口启动（PID %s），当前进程未由本服务管理。%s\n' "$YELLOW" "$process_pid" "$RESET"
    fi
    [[ -z "$service_notice" ]] || printf '  %s服务提示：%s%s\n' "$RED" "$service_notice" "$RESET"
    if [[ "$SERVICE_KIND" == legacy ]]; then printf '  系统安装：%s    数据：%s\n' "$SYSTEM_BIN" "$SYSTEM_DATA_DIR"; fi
    return 0
}

show_menu() {
    local separator='────────────────────────────────────────────────────────────────────' latest_label='[最新版本暂不可用]'
    if [[ "$LATEST_VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then latest_label="[$LATEST_VERSION]"; fi
    printf '\n  %s%s%s\n' "$BLUE" "$separator" "$RESET"
    printf '  %sXMiner 服务端 · 安装管理%s\n' "$BOLD" "$RESET"
    show_status
    printf '  %s%s部署软件%s\n' "$BLUE" "$BOLD" "$RESET"
    printf '  %s[ 1]%s 安装最新版 %s\n' "$WHITE" "$RESET" "$latest_label"
    printf '  %s[ 2]%s 更新到最新版\n' "$WHITE" "$RESET"
    printf '  %s[ 3]%s 安装指定版本       %s输入 X.XX 版本号%s\n' "$WHITE" "$RESET" "$DIM" "$RESET"
    printf '  %s%s运行管理%s\n' "$BLUE" "$BOLD" "$RESET"
    printf '  %s[ 4]%s 启动程序                   %s[ 5]%s 停止程序\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s[ 6]%s 重启程序                   %s[ 7]%s 查看运行状态\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s%s端口与服务设置%s\n' "$BLUE" "$BOLD" "$RESET"
    printf '  %s[ 8]%s 修改 Web 端口              %s[ 9]%s 查看访问设置\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s[10]%s HTTPS 设置                 %s[11]%s 解除系统连接数限制\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s[12]%s 开启 Web                   %s[13]%s 关闭 Web\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s[14]%s 开启开机自启               %s[15]%s 关闭开机自启\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s%s日志与维护%s\n' "$BLUE" "$BOLD" "$RESET"
    printf '  %s[16]%s 查看服务日志               %s[17]%s 查看运行日志\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s[18]%s 查看错误日志               %s[19]%s 清理日志\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s[20]%s 重置登录密码               %s[21]%s %s卸载程序与数据%s\n' "$WHITE" "$RESET" "$WHITE" "$RESET" "$RED" "$RESET"
    printf '  %s[22]%s 重置后台登录（root/root）  %s[23]%s 创建整套备份\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s[24]%s 恢复整套备份               %s[25]%s 清除管理 IP 白名单\n' "$WHITE" "$RESET" "$WHITE" "$RESET"
    printf '  %s[ 0] 退出%s\n' "$WHITE" "$RESET"
    printf '  %s%s%s\n' "$BLUE" "$separator" "$RESET"
    printf '  %s● 连接数限制调整后，请重启服务器，让新设置全面生效。%s\n' "$YELLOW" "$RESET"
    printf '  %s执行一项后直接返回终端。安装目录：%s%s\n' "$DIM" "$APP_DIR" "$RESET"
    printf '  %s自动比较 GitHub Linux/xminer-版本号 选择最新版；也可指定版本。%s\n' "$DIM" "$RESET"
    if [[ "$SERVICE_KIND" == legacy ]]; then printf '  %s已识别旧系统安装：沿用原程序和数据；卸载操作不会删除系统安装。%s\n' "$YELLOW" "$RESET"; fi
    printf '\n'
}

main() {
    case "${1:-}" in
        start) start_app; return $? ;; stop) stop_app; return $? ;;
        restart) restart_app; return $? ;; status) show_status; return 0 ;;
        logs) show_logs service; return $? ;;
        runtime-log) show_logs runtime; return $? ;; error-log) show_logs error; return $? ;;
        clear-logs) clear_logs; return $? ;; port) set_web_port "${2:-}"; return $? ;;
        https) set_https "${2:-}"; return $? ;;
        web) [[ "${2:-}" == on || "${2:-}" == off ]] && configure_app --configure web "$2"; return $? ;;
        autostart) [[ "${2:-}" == on || "${2:-}" == off ]] && set_autostart "$2"; return $? ;;
        show-port) show_web_port; return $? ;; reset-password) reset_password "${2:-}"; return $? ;;
        reset-admin-login) reset_admin_login; return $? ;;
        backup) instance_backup "${2:-}"; return $? ;;
        restore) instance_restore "${2:-}"; return $? ;;
        reset-management-access) reset_management_access; return $? ;;
        optimize) optimize_network; return $? ;;
        details)
            show_status
            require_host && check_service_owner || return 1
            if [[ "$SERVICE_KIND" != none ]]; then systemctl status "$SERVICE_NAME" --no-pager --full; else return 0; fi
            return $? ;;
        install) install_app; return $? ;; update) install_app 更新; return $? ;;
        install-version) install_app 安装指定版本 "${2:-}"; return $? ;;
        uninstall) uninstall_app; return $? ;;
        '')
            if [[ -n "$LATEST_VERSION_URL" ]]; then read_latest_version menu >/dev/null 2>&1 || true; fi
            ;;
        *) error '用法：bash install.sh [start|stop|restart|status|logs|runtime-log|error-log|clear-logs|port PORT/auto|https on/off|web on/off|autostart on/off|show-port|reset-password|reset-admin-login|backup PATH|restore PATH|reset-management-access|optimize|details|install|update|install-version|uninstall]'; return 2 ;;
    esac
    local choice
    show_menu
    read -e -r -p "${BOLD}${YELLOW}  输入编号 [0–25] › ${RESET}" choice || { printf '\n'; return 0; }
    printf '\n'
    case "$choice" in
        1) install_app ;; 2) install_app 更新 ;;
        3) install_app 安装指定版本 ;;
        4) start_app ;; 5) stop_app ;; 6) restart_app ;; 7) main details ;;
        8) set_web_port ;; 9) show_web_port ;; 10) set_https ;; 11) optimize_network ;;
        12) configure_app --configure web on ;; 13) configure_app --configure web off ;;
        14) set_autostart on ;; 15) set_autostart off ;; 16) show_logs service ;; 17) show_logs runtime ;;
        18) show_logs error ;; 19) clear_logs ;; 20) reset_password ;; 21) uninstall_app ;;
        22) reset_admin_login ;; 23) instance_backup ;; 24) instance_restore ;; 25) reset_management_access ;;
        0) return 0 ;; *) error '无效选项，请输入 0–25；本次已退出。'; return 2 ;;
    esac
    return $?
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
