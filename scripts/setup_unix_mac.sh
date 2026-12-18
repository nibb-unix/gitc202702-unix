#!/usr/bin/env bash

# ==============================================================================
# NIBB ゲノムインフォマティクス・トレーニングコース (GITC インフォマティクス入門)
# macOS (Apple Silicon / macOS Sequoia 15 以降) 用 解析環境自動セットアップスクリプト
#
# 動作対象環境:
#   - CPU: Apple Silicon 搭載 Mac (arm64: M1 / M2 / M3 / M4 / M5 等)
#   - OS : macOS Sequoia (15) 以降
#
# 設計方針:
#   - 新規参加者と他コース（RNA-seq入門等）受講済みの連続参加者の双方に対応する冪等設計。
#   - 不足・動作不良のソフトウェアのみを補完・修復し、既存の解析環境（Homebrew /
#     Conda / 手動配置ツール・Python 環境・シェル設定）の優先順位や設定は保護する。
#   - PEP 668 に準拠し、Homebrew 管理下の Python 環境へ --break-system-packages で
#     直接インストールすることは避け、専用仮想環境（~/.gitc_venv）を利用する。
#
# 使い方:
#   cd
#   curl -O https://raw.githubusercontent.com/nibb-unix/gitc202702-unix/main/scripts/setup_unix_mac.sh
#   bash setup_unix_mac.sh
# ==============================================================================

# 表示用のカラーコード定義
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# インストールに失敗した項目を記録する配列
FAILED_PACKAGES=()

# 既存コマンドが動的リンク切れやインタープリタ不良なく動作するか検証する関数
is_cmd_working() {
    local cmd="$1"
    local ver_cmd="$2"
    local allow_pattern="${3:-}"
    command -v "$cmd" >/dev/null 2>&1 || return 1
    local out rc
    out="$(eval "$ver_cmd" 2>&1)"
    rc=$?
    if printf '%s\n' "$out" | grep -Eiq "Can't locate|Compilation failed|dyld|Symbol not found|Abort trap|bad interpreter|Traceback|SyntaxError|ModuleNotFoundError|ImportError|No module named|Permission denied|Killed|Segmentation fault"; then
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
echo " (macOS / Apple Silicon)"
echo "============================================================"
echo ""

# ------------------------------------------------------------------------------
# 0. 実行環境の事前チェック（macOS / Apple Silicon / macOS 15+ / CLT / Homebrew）
# ------------------------------------------------------------------------------
OS_NAME="$(uname -s)"
if [ "$OS_NAME" != "Darwin" ]; then
    echo -e "${RED}[エラー] このスクリプトは macOS 専用です。${NC}"
    echo "Windows 11 (Ubuntu / WSL2) をお使いの場合は、setup_unix_win.sh を使用してください。"
    exit 1
fi

ARCH_NAME="$(uname -m)"
if [ "$ARCH_NAME" != "arm64" ]; then
    echo -e "${RED}[エラー] このスクリプトは Apple Silicon 搭載 Mac（arm64）専用です。${NC}"
    echo "検出された CPU アーキテクチャ: ${ARCH_NAME}"
    if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" = "1" ]; then
        echo ""
        echo -e "${YELLOW}[ヒント] お使いのターミナルアプリが Intel 互換モード（Rosetta 2）で起動しています。${NC}"
        echo "ターミナルを終了（Command + Q）し、Finder で「ターミナル.app」の「情報を見る」から"
        echo "「Rosetta を使用して開く」のチェックを外してから再度実行してください。"
    else
        echo "Intel プロセッサ搭載 Mac は Homebrew 公式仕様変更によりサポート対象外となります。"
    fi
    exit 1
fi

MACOS_VER="$(sw_vers -productVersion 2>/dev/null || echo '0.0')"
MACOS_MAJOR="${MACOS_VER%%.*}"
if ! [[ "$MACOS_MAJOR" =~ ^[0-9]+$ ]] || [ "$MACOS_MAJOR" -lt 15 ]; then
    echo -e "${RED}[エラー] macOS Sequoia (15) 以降が必要です。${NC}"
    echo "検出された macOS バージョン: macOS ${MACOS_VER}"
    echo "「システム設定」＞「一般」＞「ソフトウェアアップデート」から"
    echo "macOS Sequoia (15) 以降にアップデートしたうえで、再度このスクリプトを実行してください。"
    exit 1
fi

echo "検出されたシステム: macOS ${MACOS_VER} (${ARCH_NAME} / Apple Silicon)"

# ログインシェルの確認（古い Mac からの移行で bash 等になっている場合の注意喚起）
USER_LOGIN_SHELL="${SHELL:-}"
case "$USER_LOGIN_SHELL" in
    */zsh) ;;
    *)
        echo ""
        echo -e "${YELLOW}[注意] 現在のログインシェルが zsh ではありません（検出: ${USER_LOGIN_SHELL:-不明}）。${NC}"
        echo "PATH 設定は zsh 用（~/.zprofile, ~/.zshrc）に書き込まれます。"
        echo "完了後に以下のコマンドで macOS 標準の zsh へ切り替えることを推奨します:"
        echo "  chsh -s /bin/zsh"
        ;;
esac
echo ""

# Xcode Command Line Tools の確認（OS アップデート直後のリンク切れ・実体欠落も検証）
CLT_DIR="$(xcode-select -p 2>/dev/null || true)"
if [ -z "$CLT_DIR" ] || [ ! -x "$CLT_DIR/usr/bin/clang" ] || ! "$CLT_DIR/usr/bin/clang" --version >/dev/null 2>&1; then
    echo -e "${RED}[エラー] Xcode Command Line Tools が未導入、または更新が必要です。${NC}"
    echo "先に PDF マニュアル（setup_mac.pdf）の手順に従い、以下を実行してください:"
    echo "  xcode-select --install"
    echo "（※OS アップデート直後等で already installed と表示される場合は、"
    echo "  「システム設定」＞「一般」＞「ソフトウェアアップデート」から更新をご確認ください）"
    exit 1
fi

# Homebrew の検出と有効化（Apple Silicon 標準パス /opt/homebrew を優先）
BREW_BIN=""
if [ -x "/opt/homebrew/bin/brew" ]; then
    BREW_BIN="/opt/homebrew/bin/brew"
elif command -v brew >/dev/null 2>&1; then
    BREW_BIN="$(command -v brew)"
else
    echo -e "${RED}[エラー] Homebrew (brew) が見つかりませんでした。${NC}"
    echo "先に PDF マニュアル（setup_mac.pdf）の手順に従い、Homebrew をインストールしてください。"
    exit 1
fi

# 現在のスクリプト実行環境 (bash) で brew とその配下のコマンドを使えるようにする
eval "$("$BREW_BIN" shellenv bash)"
BREW_PREFIX="$("$BREW_BIN" --prefix)"
echo "使用する Homebrew: ${BREW_BIN} (prefix: ${BREW_PREFIX})"
echo ""
echo "これより不足している解析ソフトウェアのインストールを開始します。"
echo "（通信環境や Mac の性能により 5〜15 分程度かかる場合があります）"
echo ""

# ------------------------------------------------------------------------------
# 1. Homebrew データベースの更新
# ------------------------------------------------------------------------------
echo "------------------------------------------------------------"
echo " [Step 1/4] Homebrew のパッケージ情報を更新しています..."
echo "------------------------------------------------------------"
if ! brew update; then
    echo -e "${RED}[エラー] brew update に失敗しました。ネットワーク接続を確認してください。${NC}"
    exit 1
fi

# Step 1 で更新済みのため、以降のコマンド実行ごとの重複自動アップデートを抑止
export HOMEBREW_NO_AUTO_UPDATE=1

# ------------------------------------------------------------------------------
# 2. 解析ソフトウェアの一括インストール（brew install）
# ------------------------------------------------------------------------------
echo ""
echo "------------------------------------------------------------"
echo " [Step 2/4] 解析ソフトウェアを一括インストールしています..."
echo " （※途中で [y/n] と表示された場合は y を入力してください）"
echo "------------------------------------------------------------"

# すべて Homebrew 公式リポジトリ (homebrew/core) から導入可能
BREW_PACKAGES=(
    "wget"
    "bowtie2"
    "samtools"
    "cutadapt"
    "fastqc"
    "blast"
    "sratoolkit"
    "seqkit"
    "python3"
)

MISSING_BREW_PACKAGES=()

for pkg in "${BREW_PACKAGES[@]}"; do
    case "$pkg" in
        blast)
            check_target="blastn"
            check_ver_cmd="blastn -version"
            ;;
        sratoolkit)
            check_target="fasterq-dump"
            check_ver_cmd="fasterq-dump --version"
            ;;
        seqkit)
            check_target="seqkit"
            check_ver_cmd="seqkit version"
            ;;
        *)
            check_target="$pkg"
            check_ver_cmd="$pkg --version"
            ;;
    esac

    # 既に Homebrew で導入済みの場合は実動作を確認し、正常ならスキップ・破損時のみ修復
    if brew list --formula "$pkg" >/dev/null 2>&1; then
        if [ "$pkg" = "python3" ]; then
            BREW_PY_CHECK="$("$BREW_BIN" --prefix python3 2>/dev/null || echo "$BREW_PREFIX")/bin/python3"
            if [ -x "$BREW_PY_CHECK" ] && "$BREW_PY_CHECK" --version >/dev/null 2>&1; then
                echo ">>> $pkg は既に Homebrew で導入済みです（スキップ）。"
                continue
            fi
        elif is_cmd_working "$check_target" "$check_ver_cmd"; then
            echo ">>> $pkg は既に Homebrew で導入済みです（スキップ）。"
            continue
        fi
        echo -e "${YELLOW}>>> Homebrew 導入済みの $pkg に動作不良を検出したため、再インストールします...${NC}"
        if ! brew reinstall "$pkg"; then
            echo -e "${YELLOW}[警告] $pkg の再インストールに失敗しました。後続の処理を続行します。${NC}"
            FAILED_PACKAGES+=("$pkg")
        fi
        continue
    fi

    # python3 以外は、Conda 等で既に正常動作するコマンドが存在する場合も既存環境を優先してスキップ
    if [ "$pkg" != "python3" ]; then
        if is_cmd_working "$check_target" "$check_ver_cmd"; then
            echo ">>> $pkg ($check_target) は既に利用可能です（スキップ: $(command -v "$check_target")）。"
            continue
        elif command -v "$check_target" >/dev/null 2>&1; then
            echo -e "${YELLOW}>>> 既存の $check_target に動作不良を検出したため、Homebrew から導入します...${NC}"
        fi
    fi

    MISSING_BREW_PACKAGES+=("$pkg")
done

if [ ${#MISSING_BREW_PACKAGES[@]} -gt 0 ]; then
    echo ">>> 未導入のソフトウェアを一括インストール中: ${MISSING_BREW_PACKAGES[*]}"
    if ! brew install "${MISSING_BREW_PACKAGES[@]}"; then
        echo -e "${YELLOW}[警告] 一括インストールが完了しなかったため、ソフトウェアごとに再試行します...${NC}"
        for pkg in "${MISSING_BREW_PACKAGES[@]}"; do
            if brew list --formula "$pkg" >/dev/null 2>&1; then
                continue
            fi
            echo ">>> 個別インストール中: $pkg"
            if ! brew install "$pkg"; then
                echo -e "${YELLOW}[警告] $pkg のインストールに失敗しました。後続の処理を続行します。${NC}"
                FAILED_PACKAGES+=("$pkg")
            fi
        done
    fi
fi

# SRA Toolkit 未設定の新規環境のみ、公式の非対話コマンドでデフォルト設定を初期化
if [ ! -f "$HOME/.ncbi/user-settings.mkfg" ]; then
    if command -v vdb-config >/dev/null 2>&1; then
        echo ">>> SRA Toolkit の初期設定を行っています..."
        vdb-config --restore-defaults >/dev/null 2>&1 || true
    fi
fi

# ------------------------------------------------------------------------------
# 3. Python ライブラリ（numpy, HTSeq）の導入（専用仮想環境 ~/.gitc_venv・他コース互換維持）
# ------------------------------------------------------------------------------
echo ""
echo "------------------------------------------------------------"
echo " [Step 3/4] Python ライブラリ（numpy, HTSeq）を確認・導入しています..."
echo "------------------------------------------------------------"

VENV_DIR="$HOME/.gitc_venv"
BREW_PY_PREFIX="$("$BREW_BIN" --prefix python3 2>/dev/null || echo "$BREW_PREFIX")"
if [ -x "${BREW_PY_PREFIX}/bin/python3" ]; then
    BREW_PYTHON="${BREW_PY_PREFIX}/bin/python3"
elif [ -x "${BREW_PREFIX}/bin/python3" ]; then
    BREW_PYTHON="${BREW_PREFIX}/bin/python3"
else
    BREW_PYTHON="$(command -v python3 || true)"
fi

# 既存の仮想環境が破損している場合（Homebrew Python 更新後のリンク切れ等）は削除して再作成に備える
if [ -d "$VENV_DIR" ]; then
    if [ ! -x "$VENV_DIR/bin/python3" ] || ! "$VENV_DIR/bin/python3" -c "import sys" >/dev/null 2>&1; then
        echo ">>> 既存の仮想環境 ($VENV_DIR) が無効になっているため再作成します..."
        rm -rf "$VENV_DIR"
    fi
fi

# 既に専用仮想環境または現在の python3（かつ htseq-count 動作可）で利用可能な場合はスキップ
# （RNA-seq入門で numpy のみ導入済みの ~/.gitc_venv がある場合は、同じ仮想環境へ HTSeq を追記導入する）
if [ -x "$VENV_DIR/bin/python3" ] && \
   "$VENV_DIR/bin/python3" -c "import numpy, HTSeq" >/dev/null 2>&1 && \
   [ -x "$VENV_DIR/bin/htseq-count" ]; then
    echo ">>> Python ライブラリ (numpy, HTSeq) は既に $VENV_DIR に導入済みです（スキップ）。"
elif python3 -c "import numpy, HTSeq" >/dev/null 2>&1 && \
     PATH="$PATH:$HOME/bin" is_cmd_working "htseq-count" "htseq-count --version" "usage|htseq"; then
    echo ">>> Python ライブラリ (numpy, HTSeq) および htseq-count は既に利用可能です（スキップ）。"
else
    echo ">>> Homebrew Python 管理領域を保護するため、専用仮想環境 ($VENV_DIR) に導入します..."
    if [ -n "$BREW_PYTHON" ] && [ -x "$BREW_PYTHON" ]; then
        if { [ -x "$VENV_DIR/bin/pip" ] || "$BREW_PYTHON" -m venv "$VENV_DIR"; } && \
           "$VENV_DIR/bin/pip" install --quiet --upgrade pip && \
           "$VENV_DIR/bin/pip" install --quiet numpy HTSeq; then
            echo ">>> numpy と HTSeq のインストールが完了しました。"
        else
            echo ">>> 仮想環境をクリーンアップして再試行しています..."
            rm -rf "$VENV_DIR"
            if "$BREW_PYTHON" -m venv "$VENV_DIR" && \
               "$VENV_DIR/bin/pip" install --quiet --upgrade pip && \
               "$VENV_DIR/bin/pip" install --quiet numpy HTSeq; then
                echo ">>> numpy と HTSeq のインストールが完了しました。"
            else
                echo -e "${YELLOW}[警告] Python ライブラリ (numpy, HTSeq) のインストールに失敗しました。${NC}"
                FAILED_PACKAGES+=("Pythonライブラリ (numpy, HTSeq)")
            fi
        fi
    else
        echo -e "${YELLOW}[警告] python3 が見つからないため Python ライブラリの導入をスキップしました。${NC}"
        FAILED_PACKAGES+=("Pythonライブラリ (numpy, HTSeq)")
    fi
fi

# ------------------------------------------------------------------------------
# 4. シェル環境（PATH・ls 表示）の自動設定（既存設定を保護して追記）
# ------------------------------------------------------------------------------
echo ""
echo "------------------------------------------------------------"
echo " [Step 4/4] シェル環境（PATH・ls 表示）の設定を反映しています..."
echo "------------------------------------------------------------"

ZPROFILE="$HOME/.zprofile"
ZSHRC="$HOME/.zshrc"
touch "$ZPROFILE" "$ZSHRC"

# (1) Apple Silicon Mac (/opt/homebrew/bin/brew) の PATH 設定を未登録時のみ追記
if [ "$BREW_BIN" = "/opt/homebrew/bin/brew" ]; then
    BREW_ENV_LINE='eval "$(/opt/homebrew/bin/brew shellenv)"'
    if ! grep -Eq '^[[:space:]]*eval[[:space:]]+"\$\(/opt/homebrew/bin/brew[[:space:]]+shellenv([[:space:]]+zsh)?\)"' "$ZPROFILE"; then
        {
            echo ""
            echo "# Added by NIBB GITC setup script (Homebrew PATH)"
            echo "$BREW_ENV_LINE"
        } >> "$ZPROFILE"
        echo ">>> $ZPROFILE に Homebrew の PATH 設定を追記しました。"
    else
        echo ">>> $ZPROFILE には既に Homebrew の PATH 設定が存在します（スキップ）。"
    fi
fi

# (2) ~/bin ディレクトリの作成とリンク整合・PATH 設定（講義演習および htseq-count / 他コース互換用）
mkdir -p "$HOME/bin"
if [ -x "$VENV_DIR/bin/htseq-count" ] && { [ ! -e "$HOME/bin/htseq-count" ] || [ -L "$HOME/bin/htseq-count" ]; }; then
    ln -sfn "$VENV_DIR/bin/htseq-count" "$HOME/bin/htseq-count"
fi

# 他コース（RNA-seq入門）で作成された ~/bin/python シンボリックリンクが存在する場合、再作成された ~/.gitc_venv と整合させる
if [ -L "$HOME/bin/python" ] && [ -x "$VENV_DIR/bin/python3" ]; then
    ln -sfn "$VENV_DIR/bin/python3" "$HOME/bin/python"
fi

if grep -Fq "# Added by NIBB GITC setup script (User bin PATH)" "$ZPROFILE" "$ZSHRC" 2>/dev/null || \
   grep -Eq '^[[:space:]]*(export[[:space:]]+)?(PATH=|path\+=)[^#]*(\$HOME|~)/bin([:"'\''/)[:space:]]|$)' "$ZPROFILE" "$ZSHRC" 2>/dev/null; then
    echo ">>> 既存の ~/bin PATH 設定を検出しました（スキップ）。"
else
    cat << 'EOF' >> "$ZPROFILE"

# Added by NIBB GITC setup script (User bin PATH)
if [[ ":$PATH:" != *":$HOME/bin:"* ]]; then
  export PATH="$PATH:$HOME/bin"
fi
EOF
    echo ">>> $ZPROFILE に ~/bin の PATH 設定を追記しました。"
fi

case ":$PATH:" in
    *":$HOME/bin:"*) ;;
    *) export PATH="$PATH:$HOME/bin" ;;
esac

# (3) ls の色分け・種別記号表示（既存の ls 設定・CLICOLOR 設定がない場合のみ）
if grep -Eq '^[[:space:]]*[^#]*(alias[[:space:]]+ls=|ls[[:space:]]*\(\)|CLICOLOR=)' "$ZSHRC" "$ZPROFILE" 2>/dev/null || \
   grep -Fq "# Added by NIBB GITC setup script (ls color)" "$ZSHRC" 2>/dev/null; then
    echo ">>> 既存の ls 表示設定を検出しました（スキップ）。"
else
    cat << 'EOF' >> "$ZSHRC"

# Added by NIBB GITC setup script (ls color)
if [[ "$(whence -w ls 2>/dev/null)" == "ls: command" ]] && [[ -z "${CLICOLOR:-}" ]]; then
  alias ls='ls -GF'
fi
EOF
    echo ">>> $ZSHRC に ls の表示設定（既存設定優先ガード付き）を追記しました。"
fi

# ------------------------------------------------------------------------------
# 5. 環境構築セルフチェック（コマンドの存在・実行確認とバージョン表示）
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
    if printf '%s\n' "$raw_out" | grep -Eiq "Can't locate|Compilation failed|dyld|Symbol not found|Abort trap|bad interpreter|Traceback|SyntaxError|ModuleNotFoundError|ImportError|No module named|Permission denied|Killed|Segmentation fault"; then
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
check_tool "blastn (blast)" "blastn" "blastn -version"
check_tool "fasterq-dump (sratoolkit)" "fasterq-dump" "fasterq-dump --version"
check_tool "seqkit" "seqkit" "seqkit version"
check_tool "htseq-count (HTSeq)" "htseq-count" "htseq-count --version" "usage|htseq"
check_tool "python3" "python3" "python3 --version"

# Python ライブラリ（専用仮想環境 ~/.gitc_venv または既存環境）の読み込み確認
PY_LIB_VER=""
if [ -x "$VENV_DIR/bin/python3" ] && PY_LIB_VER="$("$VENV_DIR/bin/python3" -c 'import numpy, HTSeq; print(f"numpy {numpy.__version__}, HTSeq {HTSeq.__version__}")' 2>/dev/null)"; then
    echo -e "  ${GREEN}[OK]${NC} Pythonライブラリ  -->  ${PY_LIB_VER}"
elif PY_LIB_VER="$(python3 -c 'import numpy, HTSeq; print(f"numpy {numpy.__version__}, HTSeq {HTSeq.__version__}")' 2>/dev/null)"; then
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
    case "$USER_LOGIN_SHELL" in
        */zsh) ;;
        *)
            echo -e " ${YELLOW}[重要] ログインシェルを zsh に切り替えるため、続けて chsh -s /bin/zsh を実行してください。${NC}"
            ;;
    esac
    echo " 設定を確実に反映するため、一度ターミナルを完全に終了（Command + Q）して開き直してください。"
else
    echo -e " ${RED}一部のソフトウェアのインストールまたは動作確認が完了しませんでした。${NC}"
    echo " 1. 一度ターミナルを閉じて開き直し、再度 bash setup_unix_mac.sh を実行してください。"
    echo " 2. それでも [NG] が残る場合は、Wiki の「macOS 手動インストール手順」をお試しください。"
fi
echo "============================================================"
echo ""