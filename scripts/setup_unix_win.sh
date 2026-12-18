#!/usr/bin/env bash

# ==============================================================================
# NIBB ゲノムインフォマティクス・トレーニングコース (GITC インフォマティクス入門)
# Windows 11 (WSL2 / Ubuntu 24.04 LTS) 用 解析環境自動セットアップスクリプト
#
# 動作対象環境:
#   - OS : Windows 11 (サポート期間内) + WSL 2 + Ubuntu 24.04 LTS
#   - CPU: x86_64 (Intel / AMD) または aarch64 (ARM64)
#
# 設計方針:
#   - 新規参加者と他コース（RNA-seq入門等）受講済みの連続参加者の双方に対応する冪等設計。
#   - 不足・動作不良のソフトウェアのみを補完し、既存の解析環境（apt / Conda /
#     手動配置ツール・Python 環境・シェル設定）の優先順位や設定は極力変更しない。
#   - PEP 668 に準拠し、システム Python への --break-system-packages による
#     直接インストールは行わず、Ubuntu 24.04 公式パッケージのみを導入する。
#
# 使い方:
#   cd
#   curl -O https://raw.githubusercontent.com/nibb-unix/gitc202702-unix/main/scripts/setup_unix_win.sh
#   bash setup_unix_win.sh
# ==============================================================================

# 対話的な設定画面（tzdata やサービス再起動確認など）が出ないようにする
export DEBIAN_FRONTEND=noninteractive

# Ubuntu 初回起動直後のバックグラウンド自動更新による dpkg ロックを最大120秒待機する
APT_COMMON_OPTS=(-o DPkg::Lock::Timeout=120)

# 表示用のカラーコード定義
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 一時作業ディレクトリの作成と終了時の自動クリーンアップ設定
TMP_WORK="$(mktemp -d)"
cleanup() {
    if [ -n "$TMP_WORK" ] && [ -d "$TMP_WORK" ]; then
        rm -rf "$TMP_WORK"
    fi
}
trap cleanup EXIT

# インストールに失敗した項目を記録する配列
FAILED_PACKAGES=()

# 既存コマンドが共有ライブラリ切れやインタープリタ不良なく動作するか検証する関数
is_cmd_working() {
    local cmd="$1"
    local ver_cmd="$2"
    local allow_pattern="${3:-}"
    command -v "$cmd" >/dev/null 2>&1 || return 1
    local out rc
    out="$(eval "$ver_cmd" 2>&1)"
    rc=$?
    if printf '%s\n' "$out" | grep -Eiq "Can't locate|Compilation failed|symbol lookup error|error while loading shared libraries|bad interpreter|Traceback|SyntaxError|ModuleNotFoundError|ImportError|No module named|Permission denied|Killed|Segmentation fault"; then
        return 1
    fi
    if [ $rc -eq 0 ] || { [ -n "$allow_pattern" ] && printf '%s\n' "$out" | grep -Eiq "$allow_pattern"; }; then
        return 0
    fi
    return 1
}

echo ""
echo "============================================================"
echo " NIBB GITC「インフォマティクス入門」解析環境セットアップ"
echo " (Windows 11 / WSL2 / Ubuntu 24.04 LTS)"
echo "============================================================"
echo ""

# ------------------------------------------------------------------------------
# 0. 実行環境の事前チェック（Ubuntu 24.04 および対応 CPU アーキテクチャの確認）
# ------------------------------------------------------------------------------
OS_NAME="$(uname -s)"
if [ "$OS_NAME" != "Linux" ]; then
    echo -e "${RED}[エラー] このスクリプトは Windows 11 (Ubuntu 24.04 / Linux) 専用です。${NC}"
    echo "macOS をお使いの場合は、setup_unix_mac.sh を使用してください。"
    exit 1
fi

if [ -f /etc/os-release ]; then
    # shellcheck disable=SC1091
    source /etc/os-release
fi

if [ "${ID:-}" != "ubuntu" ] || [ "${VERSION_ID:-}" != "24.04" ]; then
    echo -e "${RED}[エラー] このスクリプトは Ubuntu 24.04 LTS 専用です。${NC}"
    echo "検出された OS: ${PRETTY_NAME:-不明}"
    echo "Windows 11 上の Ubuntu 24.04 LTS ターミナルから実行してください。"
    exit 1
fi

ARCH_NAME="$(uname -m)"
case "$ARCH_NAME" in
    x86_64|aarch64)
        ;;
    *)
        echo -e "${RED}[エラー] 非対応の CPU アーキテクチャです: ${ARCH_NAME}${NC}"
        exit 1
        ;;
esac

echo "検出されたシステム: ${PRETTY_NAME} (${ARCH_NAME})"
if grep -qi "microsoft" /proc/version 2>/dev/null; then
    echo "実行環境種別      : Windows Subsystem for Linux (WSL)"
fi
echo ""
echo "これより不足している解析ソフトウェアのインストールを開始します。"
echo "途中で [sudo] password for ... と表示されたら、"
echo "Ubuntu の初期設定時にご自身で決めたパスワードを入力して Enter を押してください。"
echo "（※入力中は画面に文字や * は表示されませんが正常に入力されています）"
echo ""

# sudo 権限の事前確認（ここでパスワード認証を済ませる）
if ! sudo -v; then
    echo -e "${RED}[エラー] sudo 認証に失敗しました。パスワードを確認して再実行してください。${NC}"
    exit 1
fi

# ------------------------------------------------------------------------------
# 1. apt パッケージリストの更新と基本ツールのインストール
# ------------------------------------------------------------------------------
echo "------------------------------------------------------------"
echo " [Step 1/4] Ubuntu パッケージリストを更新しています..."
echo " （※初回起動直後はバックグラウンド更新の完了を最大2分待機する場合があります）"
echo "------------------------------------------------------------"
if ! sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT_COMMON_OPTS[@]}" update; then
    echo -e "${RED}[エラー] apt パッケージリストの更新に失敗しました。ネットワーク接続を確認してください。${NC}"
    exit 1
fi

echo ""
echo "------------------------------------------------------------"
echo " [Step 2/4] 解析ソフトウェアを一括インストールしています..."
echo " （通信環境や PC の性能により 5〜15 分程度かかる場合があります）"
echo "------------------------------------------------------------"

# Ubuntu 24.04 公式リポジトリのパッケージを導入
# （Python ライブラリはシステム環境との競合を防ぐため apt 公式パッケージのみ使用）
APT_PACKAGES=(
    "curl"
    "wget"
    "unzip"
    "vim"
    "bowtie2"
    "samtools"
    "cutadapt"
    "fastqc"
    "ncbi-blast+"
    "python3"
    "python3-numpy"
    "python3-htseq"
)

MISSING_APT_PACKAGES=()
for pkg in "${APT_PACKAGES[@]}"; do
    if dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -qx "install ok installed"; then
        echo ">>> $pkg は既に apt で導入済みです（スキップ）。"
    else
        MISSING_APT_PACKAGES+=("$pkg")
    fi
done

if [ ${#MISSING_APT_PACKAGES[@]} -gt 0 ]; then
    echo ">>> 未導入のパッケージを一括インストール中: ${MISSING_APT_PACKAGES[*]}"
    if ! sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT_COMMON_OPTS[@]}" install -y \
        -o Dpkg::Options::="--force-confdef" \
        -o Dpkg::Options::="--force-confold" \
        "${MISSING_APT_PACKAGES[@]}"; then
        echo -e "${YELLOW}[警告] 一括インストールでエラーが発生したため、パッケージごとに再試行します...${NC}"
        sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT_COMMON_OPTS[@]}" install -f -y >/dev/null 2>&1 || true

        for pkg in "${MISSING_APT_PACKAGES[@]}"; do
            if dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -qx "install ok installed"; then
                continue
            fi
            echo ">>> 個別インストール中: $pkg"
            if ! sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT_COMMON_OPTS[@]}" install -y \
                -o Dpkg::Options::="--force-confdef" \
                -o Dpkg::Options::="--force-confold" \
                "$pkg"; then
                echo -e "${YELLOW}[警告] $pkg のインストールに失敗しました。後続の処理を続行します。${NC}"
                FAILED_PACKAGES+=("$pkg")
            fi
        done
    fi
fi

# ------------------------------------------------------------------------------
# 2. sratoolkit と seqkit の導入（既存環境がある場合は優先してスキップ）
# ------------------------------------------------------------------------------
echo ""
echo "------------------------------------------------------------"
echo " [Step 3/4] sratoolkit と seqkit を確認・導入しています..."
echo "------------------------------------------------------------"

mkdir -p "$HOME/bin"

# 2-1. SRA Toolkit の導入
if is_cmd_working "fasterq-dump" "fasterq-dump --version"; then
    echo ">>> sratoolkit (fasterq-dump) は既に利用可能です（スキップ: $(command -v fasterq-dump)）。"
elif [ -x "$HOME/bin/sratoolkit/bin/fasterq-dump" ] && "$HOME/bin/sratoolkit/bin/fasterq-dump" --version >/dev/null 2>&1; then
    echo ">>> sratoolkit は既に $HOME/bin/sratoolkit に配置済みです（スキップ）。"
else
    if [ "$ARCH_NAME" = "aarch64" ]; then
        # ARM64 (Snapdragon 等) は Ubuntu 24.04 公式パッケージを導入
        echo ">>> ARM64 環境のため apt 経由で sra-toolkit を導入しています..."
        if ! sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT_COMMON_OPTS[@]}" install -y \
            -o Dpkg::Options::="--force-confdef" \
            -o Dpkg::Options::="--force-confold" \
            sra-toolkit; then
            echo -e "${YELLOW}[警告] sra-toolkit のインストールに失敗しました。${NC}"
            FAILED_PACKAGES+=("sra-toolkit")
        fi
    else
        # x86_64 (一般的な Intel / AMD Windows PC) は NCBI 公式バイナリを取得
        echo ">>> sratoolkit (NCBI 公式 Ubuntu バイナリ) をダウンロード・展開しています..."
        SRA_URL="https://ftp-trace.ncbi.nlm.nih.gov/sra/sdk/current/sratoolkit.current-ubuntu64.tar.gz"
        if curl -fSL --retry 3 --retry-delay 2 --connect-timeout 30 -o "$TMP_WORK/sratoolkit.tar.gz" "$SRA_URL"; then
            if tar -zxf "$TMP_WORK/sratoolkit.tar.gz" -C "$TMP_WORK"; then
                SRA_EXTRACTED_DIR="$(find "$TMP_WORK" -maxdepth 1 -type d -name "sratoolkit.*-ubuntu64" | head -n 1)"
                if [ -n "$SRA_EXTRACTED_DIR" ]; then
                    rm -rf "$HOME/bin/sratoolkit"
                    mv "$SRA_EXTRACTED_DIR" "$HOME/bin/sratoolkit"
                    echo ">>> sratoolkit の配置が完了しました。"
                else
                    echo -e "${YELLOW}[警告] sratoolkit の展開ディレクトリが見つかりませんでした。${NC}"
                    FAILED_PACKAGES+=("sratoolkit")
                fi
            else
                echo -e "${YELLOW}[警告] sratoolkit アーカイブの展開に失敗しました。${NC}"
                FAILED_PACKAGES+=("sratoolkit")
            fi
        else
            echo -e "${YELLOW}[警告] sratoolkit のダウンロードに失敗しました。${NC}"
            FAILED_PACKAGES+=("sratoolkit")
        fi
    fi
fi

# SRA Toolkit 未設定の新規環境のみ、公式の非対話コマンドでデフォルト設定を初期化
if [ ! -f "$HOME/.ncbi/user-settings.mkfg" ]; then
    if PATH="$PATH:$HOME/bin/sratoolkit/bin" command -v vdb-config >/dev/null 2>&1; then
        echo ">>> SRA Toolkit の初期設定を行っています..."
        PATH="$PATH:$HOME/bin/sratoolkit/bin" vdb-config --restore-defaults >/dev/null 2>&1 || true
    fi
fi

# 2-2. seqkit の導入（既存コマンドを優先し、未導入・破損時のみ公式バイナリを取得）
SEQKIT_VER="v2.14.0"
if is_cmd_working "seqkit" "seqkit version"; then
    echo ">>> seqkit は既に利用可能です（スキップ: $(command -v seqkit)）。"
elif [ -x "$HOME/bin/seqkit" ] && "$HOME/bin/seqkit" version >/dev/null 2>&1; then
    echo ">>> seqkit は既に $HOME/bin/seqkit に配置済みです（スキップ）。"
else
    echo ">>> seqkit ($SEQKIT_VER) をダウンロード・展開しています..."
    if [ "$ARCH_NAME" = "aarch64" ]; then
        SEQKIT_URL="https://github.com/shenwei356/seqkit/releases/download/${SEQKIT_VER}/seqkit_linux_arm64.tar.gz"
    else
        SEQKIT_URL="https://github.com/shenwei356/seqkit/releases/download/${SEQKIT_VER}/seqkit_linux_amd64.tar.gz"
    fi

    if curl -fSL --retry 3 --retry-delay 2 --connect-timeout 30 -o "$TMP_WORK/seqkit.tar.gz" "$SEQKIT_URL"; then
        if tar -zxf "$TMP_WORK/seqkit.tar.gz" -C "$TMP_WORK" && [ -f "$TMP_WORK/seqkit" ]; then
            install -m 0755 "$TMP_WORK/seqkit" "$HOME/bin/seqkit"
            echo ">>> seqkit ($SEQKIT_VER) の配置が完了しました。"
        else
            echo -e "${YELLOW}[警告] seqkit の展開または実行ファイルの検出に失敗しました。${NC}"
            FAILED_PACKAGES+=("seqkit")
        fi
    else
        echo -e "${YELLOW}[警告] seqkit のダウンロードに失敗しました。${NC}"
        FAILED_PACKAGES+=("seqkit")
    fi
fi

# ------------------------------------------------------------------------------
# 3. シェル環境（PATH・ls 表示）の自動設定（~/.bashrc・既存環境の優先順位を維持）
# ------------------------------------------------------------------------------
echo ""
echo "------------------------------------------------------------"
echo " [Step 4/4] シェル環境（PATH・ls 表示）の設定を反映しています..."
echo "------------------------------------------------------------"

RC_FILE="$HOME/.bashrc"
touch "$RC_FILE"

# (1) ~/bin および ~/bin/sratoolkit/bin の PATH 設定（他コースと共通目印で重複防止）
if grep -Fq "# Added by NIBB GITC setup script (User bin PATH)" "$RC_FILE" || \
   grep -Fq 'export PATH="$PATH:$HOME/bin:$HOME/bin/sratoolkit/bin"' "$RC_FILE"; then
    echo ">>> $RC_FILE には既に GITC の PATH 設定が存在します（スキップ）。"
else
    cat << 'EOF' >> "$RC_FILE"

# Added by NIBB GITC setup script (User bin PATH)
case ":$PATH:" in
    *":$HOME/bin:"*) ;;
    *) [ -d "$HOME/bin" ] && export PATH="$PATH:$HOME/bin" ;;
esac
if [ -d "$HOME/bin/sratoolkit/bin" ]; then
    case ":$PATH:" in
        *":$HOME/bin/sratoolkit/bin:"*) ;;
        *) export PATH="$PATH:$HOME/bin/sratoolkit/bin" ;;
    esac
fi
EOF
    echo ">>> $RC_FILE に PATH 設定（重複防止ガード付き）を追記しました。"
fi

# 現在のスクリプト実行環境にも PATH を即時適用（重複なし）
case ":$PATH:" in
    *":$HOME/bin:"*) ;;
    *) export PATH="$PATH:$HOME/bin" ;;
esac
if [ -d "$HOME/bin/sratoolkit/bin" ]; then
    case ":$PATH:" in
        *":$HOME/bin/sratoolkit/bin:"*) ;;
        *) export PATH="$PATH:$HOME/bin/sratoolkit/bin" ;;
    esac
fi

# (2) ls の色分け表示設定（Ubuntu 標準の alias ls='ls --color=auto' 等がある場合は尊重してスキップ）
if grep -Eq '^[[:space:]]*[^#]*(alias[[:space:]]+ls=|ls[[:space:]]*\(\))' "$RC_FILE" "$HOME/.bash_aliases" 2>/dev/null || \
   grep -Fq "# Added by NIBB GITC setup script (ls color)" "$RC_FILE" 2>/dev/null; then
    echo ">>> 既存の ls 表示設定（Ubuntu 標準設定等）を検出しました（スキップ）。"
else
    cat << 'EOF' >> "$RC_FILE"

# Added by NIBB GITC setup script (ls color)
if [[ "$(type -t ls 2>/dev/null)" == "file" ]]; then
    alias ls='ls -F --color=auto'
fi
EOF
    echo ">>> $RC_FILE に ls の表示設定（既存設定優先ガード付き）を追記しました。"
fi

# ------------------------------------------------------------------------------
# 4. 環境構築セルフチェック（コマンドの存在・実行確認とバージョン表示）
# ------------------------------------------------------------------------------
echo ""
echo "============================================================"
echo " 環境構築セルフチェック結果"
echo "============================================================"

ALL_OK=true

check_tool() {
    local label="$1"
    local cmd="$2"
    local ver_cmd="$3"
    local allow_pattern="${4:-}"

    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo -e "  ${RED}[NG]${NC} $label （コマンドが見つかりません）"
        ALL_OK=false
        return
    fi

    local raw_out rc ver_line
    raw_out="$(eval "$ver_cmd" 2>&1)"
    rc=$?
    ver_line="$(printf '%s\n' "$raw_out" | awk 'NF {print; exit}')"

    local is_err=false
    if printf '%s\n' "$raw_out" | grep -Eiq "Can't locate|Compilation failed|symbol lookup error|error while loading shared libraries|bad interpreter|Traceback|SyntaxError|ModuleNotFoundError|ImportError|No module named|Permission denied|Killed|Segmentation fault"; then
        is_err=true
    fi

    if [ "$is_err" = false ] && [ -n "$ver_line" ] && { [ $rc -eq 0 ] || { [ -n "$allow_pattern" ] && printf '%s\n' "$raw_out" | grep -Eiq "$allow_pattern"; }; }; then
        echo -e "  ${GREEN}[OK]${NC} $label  -->  ${ver_line}"
    else
        echo -e "  ${RED}[NG]${NC} $label （実行ファイルの動作エラー）"
        ALL_OK=false
    fi
}

check_tool "curl" "curl" "curl --version"
check_tool "wget" "wget" "wget --version"
check_tool "unzip" "unzip" "unzip -v"
check_tool "vim" "vim" "vim --version"
check_tool "bowtie2" "bowtie2" "bowtie2 --version"
check_tool "samtools" "samtools" "samtools --version"
check_tool "cutadapt" "cutadapt" "cutadapt --version"
check_tool "fastqc" "fastqc" "fastqc --version"
check_tool "blastn (ncbi-blast+)" "blastn" "blastn -version"
check_tool "fasterq-dump (sratoolkit)" "fasterq-dump" "fasterq-dump --version"
check_tool "seqkit" "seqkit" "seqkit version"
check_tool "htseq-count (HTSeq)" "htseq-count" "htseq-count --version" "usage|htseq"
check_tool "python3 (/usr/bin/python3)" "/usr/bin/python3" "/usr/bin/python3 --version"

# apt で導入したシステム Python 上のライブラリ読み込み確認
if [ -x /usr/bin/python3 ] && PY_LIB_VER="$(/usr/bin/python3 -c 'import numpy, HTSeq; print(f"numpy {numpy.__version__}, HTSeq {HTSeq.__version__}")' 2>/dev/null)"; then
    echo -e "  ${GREEN}[OK]${NC} Pythonライブラリ  -->  ${PY_LIB_VER}"
else
    echo -e "  ${RED}[NG]${NC} Pythonライブラリ (numpy, HTSeq)"
    ALL_OK=false
fi

if [ ${#FAILED_PACKAGES[@]} -gt 0 ]; then
    ALL_OK=false
    echo "------------------------------------------------------------"
    echo -e " ${YELLOW}[警告] インストールに失敗した項目:${NC} ${FAILED_PACKAGES[*]}"
fi

echo "============================================================"
if [ "$ALL_OK" = true ]; then
    echo -e " ${GREEN}すべてのソフトウェアの準備が正常に完了しました！${NC}"
    echo " 設定を確実に反映するため、一度ターミナルを閉じて開き直してください。"
else
    echo -e " ${RED}一部のソフトウェアのインストールまたは動作確認が完了しませんでした。${NC}"
    echo " 1. 一度ターミナルを閉じて開き直し、再度 bash setup_unix_win.sh を実行してください。"
    echo " 2. それでも [NG] が残る場合は、Wiki の「Windows 11 手動インストール手順」をお試しください。"
fi
echo "============================================================"
echo ""