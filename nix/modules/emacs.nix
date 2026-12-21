{
  config,
  pkgs,
  ...
}:
let
  python = pkgs.python3;
  elispAutofmt = pkgs.writeShellScriptBin "elisp-autofmt" ''
    if [ "$#" -eq 0 ]; then
      echo "usage: elisp-autofmt FILE..." >&2
      exit 2
    fi

    emacs_args=(
      --batch
      --quick
      --eval '(setq elisp-autofmt-python-bin "${python}/bin/python3")'
      --eval '(require (quote elisp-autofmt))'
    )

    for file in "$@"; do
      emacs_args+=(
        --file "$file"
        --funcall elisp-autofmt-buffer-to-file
      )
    done

    exec ${config.programs.emacs.finalPackage}/bin/emacs \
      "''${emacs_args[@]}"
  '';
in
{
  programs.emacs = {
    enable = true;
    package = pkgs.emacs-macport;
    extraPackages =
      epkgs:
      let
        treesitGrammars = epkgs.treesit-grammars.with-grammars (grammars: [
          grammars.tree-sitter-elisp
          grammars.tree-sitter-markdown
          grammars.tree-sitter-markdown-inline
          grammars.tree-sitter-nix
          grammars.tree-sitter-r
        ]);
        # Poppler 26.06.0 crashes while rendering on macOS because its GLib
        # page mutex is not initialised.  Remove this override once nixpkgs
        # provides Poppler 26.07.0 or newer.
        popplerFixed = pkgs.poppler.overrideAttrs (_: {
          version = "26.07.0";
          src = pkgs.fetchurl {
            url = "https://poppler.freedesktop.org/poppler-26.07.0.tar.xz";
            hash = "sha256-MEgy9I+KR/3KkMa20faE5o83wQyaBybzRfTKnfTKAeI=";
          };
        });
        pdfTools = epkgs.pdf-tools.overrideAttrs (old: {
          buildInputs = map (
            input: if input.pname or "" == "poppler-glib" then popplerFixed else input
          ) old.buildInputs;
        });
        pdfKeynav = epkgs.melpaBuild {
          pname = "pdf-keynav";
          version = "0-unstable-2022-11-20";
          src = pkgs.fetchFromGitHub {
            owner = "orgtre";
            repo = "pdf-tools";
            rev = "e9a4fb4059753fc3305241ea51e0e9c8f42a5047";
            hash = "sha256-UeI7dpqNDsFvySwJxRLdvo/Lx7Oy9fIdF+c/GOBnPY8=";
          };
          files = ''("lisp/pdf-keynav.el")'';
          # pdf-tools added the PAGE argument after pdf-keynav's last update.
          postPatch = ''
            substituteInPlace lisp/pdf-keynav.el \
              --replace-fail ':width width))))' \
              $':width width)\n     page)))' \
              --replace-fail '(list (pdf-keynav-get-region-rpos))' \
              '(list (pdf-view-current-page) (pdf-keynav-get-region-rpos))'
          '';
          packageRequires = [
            pdfTools
            epkgs.dash
            epkgs.s
          ];
          # Requiring pdf-annot while byte-compiling starts epdfinfo, which
          # cannot use Nix's non-existent sandbox home directory.
          ignoreCompilationError = true;
        };
        markdownModern = epkgs.trivialBuild {
          pname = "markdown-modern";
          version = "2.2.0-unstable-2026-11-30";
          src = pkgs.fetchFromGitHub {
            owner = "rjprins";
            repo = "markdown-modern";
            rev = "545b7023e8d9008dfac1a61ea37dc40bff6994aa";
            hash = "sha256-zv0R3xBVx1gg097o4O8R9seWinS+EGv67qvLvodpNvg=";
          };
          sourceRoot = "source/lisp";
        };
        grease = epkgs.trivialBuild {
          pname = "grease";
          version = "0-unstable-2026-07-21";
          src = pkgs.fetchFromGitHub {
            owner = "mwac-dev";
            repo = "grease.el";
            rev = "5e65843f257b71d195a59d1f4e66570e9b5107fc";
            hash = "sha256-yDfiXEARN61Bh9QV29HGe9llwP9GY6R2PCac1Fo7rhw=";
          };
          packageRequires = with epkgs; [
            evil
            nerd-icons
          ];
        };
        acpLatest = epkgs.trivialBuild {
          pname = "acp";
          version = "0.20.3";
          src = pkgs.fetchFromGitHub {
            owner = "xenodium";
            repo = "acp.el";
            rev = "041470ecff003630e03f061584d41071c36f0124";
            hash = "sha256-M+Y3tkHHVoT993uZcgaKogLBZOwmjIzSauylVedxfKA=";
          };
        };
        shellMakerLatest = epkgs.trivialBuild {
          pname = "shell-maker";
          version = "0.98.5";
          src = pkgs.fetchFromGitHub {
            owner = "xenodium";
            repo = "shell-maker";
            rev = "6745635b4f5e62c3fe07a0f09b8dd4d92b79839d";
            hash = "sha256-pro1UiOt8hX7ykXIRRoss8v+frEhsiEV/We/6xl37UU=";
          };
        };
        agentShellLatest = epkgs.trivialBuild {
          pname = "agent-shell";
          version = "0.99.7";
          src = pkgs.fetchFromGitHub {
            owner = "xenodium";
            repo = "agent-shell";
            rev = "ec27517ba51f84eec58ef10de7cf5ae7d499c0f5";
            hash = "sha256-17mpX9GgkZiGJ4IHKQswmKhpsSs97rE9cCmjPi9c8Ak=";
          };
          packageRequires = [
            acpLatest
            shellMakerLatest
          ];
        };
      in
      with epkgs;
      [
        treesitGrammars
        nix-ts-mode
        treesit-fold
        elisp-autofmt
        dashboard
        doom-themes
        mini-echo
        vertico
        vertico-posframe
        marginalia
        orderless
        corfu
        consult
        consult-dir
        helpful
        ace-window
        avy
        tabgo
        tabspaces
        treemacs
        treemacs-evil
        treemacs-magit
        nerd-icons
        treemacs-nerd-icons
        treemacs-tab-bar
        popper
        evil
        evil-collection
        ess
        magit
        diff-hl
        forge
        gptel
        gptel-magit
        markdown-mode
        markdownModern
        olivetti
        pdfTools
        pdfKeynav
        vterm
        kkp
        eat
        agentShellLatest
        grease
      ];
  };

  home.packages = [
    elispAutofmt
    (pkgs.writeShellScriptBin "magit" ''
      export JLS_EMACS_PROFILE=magit

      if ! ${config.programs.emacs.finalPackage}/bin/emacsclient \
        --socket-name=magit \
        --eval t >/dev/null 2>&1; then
        ${config.programs.emacs.finalPackage}/bin/emacs --daemon=magit
      fi

      exec ${config.programs.emacs.finalPackage}/bin/emacsclient \
        --socket-name=magit \
        --tty \
        --eval '(setq jls/quick-magit-session t)' \
        --eval '(magit-status)' \
        --eval '(setq jls/quick-magit-directory default-directory)'
    '')
    (pkgs.writeShellScriptBin "dired" ''
      export JLS_EMACS_PROFILE=dired
      exec ${config.programs.emacs.finalPackage}/bin/emacsclient \
        --socket-name=dired \
        --alternate-editor="" \
        --tty \
        -- "''${1:-$PWD}"
    '')
    (pkgs.writeShellScriptBin "cdmacs-picker" ''
      if [ "$#" -ne 1 ]; then
        echo "usage: cdmacs-picker OUTPUT-FILE" >&2
        exit 2
      fi

      : > "$1"
      export JLS_EMACS_PROFILE=cdmacs
      exec ${config.programs.emacs.finalPackage}/bin/emacsclient \
        --socket-name=cdmacs \
        --alternate-editor="" \
        --tty \
        --eval "(jls/cdmacs-start \"$1\")"
    '')
    (pkgs.writeShellScriptBin "pimacs" ''
      export JLS_EMACS_PROFILE=agent-shell
      export JLS_PIMACS_CWD="$PWD"
      exec ${config.programs.emacs.finalPackage}/bin/emacsclient \
        --socket-name=agent-shell \
        --alternate-editor="" \
        --tty \
        --eval '
          (let ((client-directory (getenv "JLS_PIMACS_CWD")))
            (when (and client-directory
                       (file-in-directory-p default-directory
                                            temporary-file-directory))
              (setq default-directory
                    (file-name-as-directory client-directory)))
            (agent-shell-pi-start-agent))'
    '')
  ];

  home.file.".config/emacs/init.el".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/projects/dotfiles/emacs/init.el";

  home.file.".config/emacs/early-init.el".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/projects/dotfiles/emacs/early-init.el";

  home.file.".config/emacs/config-elisp".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/projects/dotfiles/emacs/config-elisp";

  home.file.".config/emacs/nix-paths.el".text = ''
    ;;; nix-paths.el --- Nix-injected store paths -*- lexical-binding: t; -*-
    ;;; Commentary:
    ;; Generated by Home Manager (nix/modules/emacs.nix). Do not edit.
    ;;; Code:
    (setq elisp-autofmt-python-bin "${python}/bin/python3")
    (setq jls-fd-program "${pkgs.fd}/bin/fd")
    (setq jls-nixd-program "${pkgs.nixd}/bin/nixd")
    (setq jls-nixfmt-program "${pkgs.nixfmt}/bin/nixfmt")
    (setq jls-treefmt-program "${pkgs.treefmt}/bin/treefmt")
    (provide 'nix-paths)
    ;;; nix-paths.el ends here
  '';
}
