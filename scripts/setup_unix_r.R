# ==============================================================================
# NIBB ゲノムインフォマティクス・トレーニングコース (GITC) — インフォマティクス入門
# R 必須パッケージ一括セットアップ＆セルフチェックスクリプト
#
# 対象パッケージ:
#   - coop, gplots (CRAN)
#
# 設計方針:
#   - 新規参加者と他コース（RNA-seq入門等）受講済みの連続参加者の双方に対応する冪等設計。
#   - 導入済みのパッケージはスキップし、既存の R ライブラリ環境や他コース用パッケージは変更しない。
#   - local() スコープ内で実行し、ユーザーのグローバル環境（変数・options）を汚染しない。
#
# 使い方（R または RStudio のコンソール画面に以下の1行を貼り付けて Enter）:
#   source("https://raw.githubusercontent.com/nibb-unix/gitc202702-unix/main/scripts/setup_unix_r.R")
# ==============================================================================

local({
  cat("\n============================================================\n")
  cat(" NIBB GITC「インフォマティクス入門」R パッケージ自動セットアップ\n")
  cat("============================================================\n\n")

  sys_name <- Sys.info()[["sysname"]]
  r_ver    <- paste(R.version$major, R.version$minor, sep = ".")
  r_arch   <- R.version$arch

  # ----------------------------------------------------------------------------
  # 0. 実行環境の事前チェック（WSL内 Linux版R の誤起動防止・R バージョン・アーキテクチャ）
  # ----------------------------------------------------------------------------
  if (identical(sys_name, "Linux") && file.exists("/proc/version")) {
    proc_ver <- paste(readLines("/proc/version", warn = FALSE), collapse = " ")
    if (grepl("microsoft|wsl", proc_ver, ignore.case = TRUE)) {
      stop(
        "\n[エラー] Ubuntu (WSL2) 内の Linux 版 R で実行されています。\n",
        "本コースではグラフ描画やマウス操作のため、Windows 側にインストールした\n",
        "「R」（または「RStudio」）のコンソール画面から実行してください。\n",
        "（Ubuntu の R を終了するには q(\"no\") と入力して Enter を押してください）\n",
        call. = FALSE
      )
    }
  }

  cat(sprintf("検出された環境: %s (%s) / R %s\n", sys_name, r_arch, r_ver))

  if (utils::compareVersion(r_ver, "4.3.0") < 0) {
    warning(
      "お使いの R のバージョン (", r_ver, ") が古いため、バイナリ版パッケージが導入できない場合があります。\n",
      "エラーが出る場合は CRAN (https://cloud.r-project.org/) から最新の R 4.x へ更新してください。",
      immediate. = TRUE, call. = FALSE
    )
  }

  if (identical(sys_name, "Darwin") && identical(r_arch, "x86_64")) {
    warning(
      "Apple Silicon Mac 上で Intel 版の R (x86_64) が動作している可能性があります。\n",
      "パッケージ導入に失敗する場合は R-4.x.x-arm64.pkg をインストールしてください。",
      immediate. = TRUE, call. = FALSE
    )
  }

  # ----------------------------------------------------------------------------
  # 1. セッション設定（CRAN ミラー・通信タイムアウト延長・ソースコンパイル回避）
  # ----------------------------------------------------------------------------
  old_opts <- options(
    repos = c(CRAN = "https://cloud.r-project.org"),
    timeout = max(600, getOption("timeout", 60)),
    install.packages.compile.from.source = "never"
  )
  on.exit(options(old_opts), add = TRUE)

  # 書き込み可能な個人用ライブラリパスの確保（Windows 初回実行時の権限エラー・確認ポップアップ回避）
  target_lib <- .libPaths()[1]
  if (file.access(target_lib, 2) != 0) {
    user_lib <- Sys.getenv("R_LIBS_USER")
    if (nzchar(user_lib)) {
      cat(sprintf(">>> 個人用ライブラリフォルダを作成しています: %s\n", user_lib))
      dir.create(user_lib, recursive = TRUE, showWarnings = FALSE)
      if (dir.exists(user_lib)) {
        .libPaths(unique(c(normalizePath(user_lib, winslash = "/"), .libPaths())))
      }
    }
  }
  cat(sprintf("インストール先ライブラリ: %s\n\n", .libPaths()[1]))

  # ----------------------------------------------------------------------------
  # 2. 導入対象パッケージ一覧（CRAN 2 個：他コース setup_rnaseq_r.R の部分集合）
  # ----------------------------------------------------------------------------
  cran_pkgs <- c("coop", "gplots")

  is_pkg_ready <- function(pkg) {
    tryCatch(suppressWarnings(requireNamespace(pkg, quietly = TRUE)),
             error = function(e) FALSE)
  }

  # ----------------------------------------------------------------------------
  # 3. CRAN パッケージの確認・導入（不足分のみ）
  # ----------------------------------------------------------------------------
  cat("------------------------------------------------------------\n")
  cat(" [Step 1/2] CRAN パッケージを確認・導入しています...\n")
  cat("------------------------------------------------------------\n")

  missing_cran <- cran_pkgs[!vapply(cran_pkgs, is_pkg_ready, logical(1))]
  if (length(missing_cran) == 0) {
    cat(sprintf(">>> CRAN パッケージ (%d個) はすべて導入済みです（スキップ）。\n", length(cran_pkgs)))
  } else {
    cat(">>> 未導入の CRAN パッケージを一括導入中:", paste(missing_cran, collapse = ", "), "\n")
    tryCatch(
      utils::install.packages(missing_cran),
      error = function(e) message("[警告] 一括導入中にエラーが発生しました: ", conditionMessage(e))
    )
    still_missing_cran <- missing_cran[!vapply(missing_cran, is_pkg_ready, logical(1))]
    for (pkg in still_missing_cran) {
      cat(">>> 個別再試行中:", pkg, "\n")
      tryCatch(utils::install.packages(pkg), error = function(e) NULL)
    }
  }

  # ----------------------------------------------------------------------------
  # 4. 全必須パッケージのロード・バージョン確認（セルフチェック）
  # ----------------------------------------------------------------------------
  cat("\n============================================================\n")
  cat(" [Step 2/2] R パッケージ導入セルフチェック結果\n")
  cat("============================================================\n")

  chk <- vapply(cran_pkgs, is_pkg_ready, logical(1))
  for (i in seq_along(cran_pkgs)) {
    pkg <- cran_pkgs[i]
    if (chk[i]) {
      ver <- as.character(utils::packageVersion(pkg))
      cat(sprintf("  [OK] %-18s -->  %s\n", pkg, ver))
    } else {
      cat(sprintf("  [NG] %-18s （未導入または読み込みエラー）\n", pkg))
    }
  }

  cat("============================================================\n")
  if (all(chk)) {
    cat(sprintf(" [OK] 全 %d 個の必須 R パッケージの準備が正常に完了しました！\n", length(cran_pkgs)))
    cat(" 続いて Wiki の「Step 4：サンプルデータの準備」（公開前は「宿題」）へお進みください。\n")
  } else {
    failed <- cran_pkgs[!chk]
    cat(sprintf(" [NG] 以下の %d 個のパッケージが完了しませんでした:\n      %s\n",
                length(failed), paste(failed, collapse = ", ")))
    cat(" -> 一度 R を再起動してから、もう一度同じ source(...) コマンドを実行してください。\n")
    cat(" -> 解消しない場合は Wiki「Step 3」の手動インストール手順をお試しください。\n")
  }
  cat("============================================================\n\n")
})
