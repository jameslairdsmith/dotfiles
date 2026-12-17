# Emacs config TODO

A running list of things to do, decide, or revisit for the fresh Emacs config.
Captured from the rebuild thread. Roughly ordered: open decisions first, then
the planned build-out, then enhancements and ideas.

## Open decisions (needed before some steps)

- [ ] **Completion stack** — choose between the familiar
      `ivy`/`counsel`/`swiper` stack (from the old config) and the modern
      `vertico` + `consult` + `marginalia` + `orderless` stack. Drives several
      keybindings below.
- [x] **Evil / Vim emulation** — enabled locally in programming, Magit and
      Dired buffers, with mode-specific integrations from `evil-collection`.
- [x] **Modeline** — `mini-echo` provides one frame-wide status line in the
      echo area for full editor sessions.
- [ ] **Line numbers** — re-add `column-number-mode` and
      `global-display-line-numbers-mode` (with the per-mode disable for org,
      term, shell and eshell), or leave them off. Removed during Step 2a.

## Planned build-out (next steps)

- [ ] **Completion stack** — implement once decided (see above).
- [ ] **Nix editing support** — add the complete Nix-first editing stack:
  - [ ] Add `nix-mode` through Nix `extraPackages` for `.nix` file detection,
        syntax highlighting, indentation and Nix commands.
  - [ ] Configure built-in Eglot to start `nixd` automatically in `nix-mode`,
        providing completion, Flymake diagnostics, Eldoc documentation, xref
        navigation/references and symbol renaming.
  - [ ] Inject absolute `nixd` and `nixfmt` store paths through the generated
        `nix-paths.el`, rather than relying on the environment inherited by
        GUI Emacs.
  - [ ] Enable `nix-format-on-save-mode` with `nixfmt`; integrate Nix buffers
        with `jls/save-buffer` as appropriate.
  - [ ] Revisit explicit nixd/Eglot workspace configuration only if nixd's
        defaults prove insufficient. Nixd cannot currently infer which flake
        input, Home Manager configuration or nix-darwin host should provide
        option completion. If needed, define the dotfiles expressions once in
        Nix and generate settings for both Emacs and Neovim rather than
        maintaining duplicate configuration.
  - [ ] Add Nix-managed `corfu` and initially enable `corfu-mode` only in Nix
        buffers for popup completion supplied by Eglot; consider enabling it
        more broadly later.
  - [ ] Put the configuration in a new lexical-binding module,
        `emacs/config-elisp/jls-editing-nix.el`, loaded by the `full` profile.
- [ ] **R / ESS** — complete the remaining R editing setup:
  - [ ] Port the wanted parts of the old setup: `company` (script-only),
        `company-R-args`, `ess-rdired` on a key, and the
        `display-buffer-alist` layout for `*R*`/`*R Dired*`/`*Help*`.
  - [ ] Wire the R binary from `r.nix` the Nix way by injecting its store path
        through `nix-paths.el`, rather than relying on `PATH`.
  - [ ] Replace ESS's implicit `lintr`/Flymake path with Jarl diagnostics using
        the full R language server stack: Jarl → R `languageserver` → Eglot →
        Flymake. Retain `languageserver` for R completion, documentation and
        navigation rather than using `jarl server` as Eglot's sole server.
    - [ ] Add a recent Jarl executable through Nix and inject its absolute store
          path where needed. Pinned Nixpkgs currently provides Jarl 0.5.0.
    - [ ] Update or override R `languageserver` from the currently pinned 0.3.18
          to at least 0.3.21, which introduced the Jarl diagnostics backend.
    - [ ] Configure `languageserver.diagnostics_backend` as `"jarl"`, start
          Eglot automatically in `ess-r-mode`, and disable `ess-use-flymake` so
          ESS does not run a duplicate `lintr` backend.
    - [ ] Keep automatic fixes explicit at first: use `jarl check . --fix`, then
          Air for formatting and inspect the Git diff. The `languageserver`
          Jarl adapter currently forwards diagnostics but not Jarl's native LSP
          fix and suppression code actions.
    - [ ] Do not add a custom Jarl Flymake backend initially. Revisit direct
          `jarl server` or a separate asynchronous CLI backend only if native
          editor code actions become more valuable than the simpler single
          `languageserver` connection.
- [x] **Magit** — added via Nix `extraPackages` and configured.
- [ ] **Org mode** — minimal config for notes/capture. (Decided against the old
      literate/`org-transclusion` tangling workflow.)
- [x] **which-key** — discoverability for prefixes; was in the old config.
- [ ] **helpful** — nicer `*Help*` buffers; was in the old config.
- [x] **Project management** — built-in `project.el` with Tabspaces project
      workspaces, isolated buffer lists and Consult/Vertico project commands.
- [ ] **Transparent Worktrunk project roots** — keep each Worktrunk repository
      container (for example, `~/projects/jls/`) as the sole `project.el` and
      Tabspaces project, while opening its files from one selected child
      worktree. Implement this entirely in Elisp, without invoking Git or
      Worktrunk executables:
  - [ ] Persist an alist from logical project roots to selected worktree roots
        with `savehist-additional-variables`. Save it in the existing
        `~/.config/emacs/history` file and call `savehist-save` immediately
        after changing a selection.
  - [ ] Recognise the existing Worktrunk layout by reading the container's
        `.git` indirection file and checking that it resolves to `.bare`.
  - [ ] Discover candidate worktrees among immediate child directories by
        reading their `.git` files and verifying that each Git directory lies
        under the container's `.bare/worktrees/` directory.
  - [ ] When opening a Worktrunk-managed project, reuse its saved worktree when
        it remains valid. Select and remember the only candidate
        automatically, prompt when several candidates exist, and prompt again
        when a saved selection is stale. Report an actionable error when no
        worktree exists.
  - [ ] Keep the logical project root as the project picker and Tabspaces
        identity, but store both the logical root and selected working root as
        workspace parameters. Make file-oriented project commands use the
        working root so the project looks like an ordinary non-Worktrunk
        checkout.
  - [ ] Keep an open workspace attached to the worktree with which it was
        opened. Add an explicit command for changing the saved selection; do
        not silently retarget live buffers when the selection changes.
  - [ ] Ensure the mapping variable is registered before `savehist-mode` loads
        `~/.config/emacs/history`, despite `jls-interface` currently loading
        before `jls-projects`.
  - [ ] Leave Magit and `cdmacs` integration out of the initial implementation.
- [ ] **rainbow-delimiters** — from the old config, for prog modes.

## Restore / rebind (deferred from earlier steps)

- [x] Leave `s-f` unbound; `consult-fd` uses the active workspace's project
      root directly.
- [ ] `s-b` → switch buffer (was `counsel-switch-buffer`).
- [ ] `s-D` → dired in the current directory (`jls/open-dired-local`).
- [ ] `s-t` → choose/load theme (was `counsel-load-theme`).

## Enhancements / ideas

- [x] **Theme follows macOS appearance** — auto-switches between Modus Operandi
      and Modus Vivendi. GUI Emacs uses the Mac port's appearance-change hook;
      terminal Emacs polls the macOS setting because application appearance
      events are unavailable without a GUI frame. Mirrors the Ghostty config
      (`dark:Modus Vivendi, light:Modus Operandi`).
- [ ] **Lower GC after startup** — `early-init.el` raises `gc-cons-threshold` to
      64 MiB but never lowers it. Reset it (or a sensible value) after init, or
      adopt `gcmh`.
- [ ] **Font** — the old config used Fira Code (with ligatures). Decide on a
      font and provide it via Nix (a font package) rather than assuming it's
      installed.
- [ ] **Extend the save dispatch** — `jls/save-buffer` dispatches on major mode;
      add savers/formatters for other languages (Nix is covered in the planned
      editing stack above; add R and others), each wired the Nix way.
      Alternatively evaluate `apheleia` as a unified async format-on-save
      framework instead of the bespoke dispatch.
- [x] **CLI elisp formatter** — expose
      `elisp-autofmt-buffer-to-file` through the Nix-managed `elisp-autofmt`
      command and use it as treefmt's formatter for Emacs Lisp files.
- [ ] **Dashboard icons** — enable icons on the startup dashboard by adding
      `nerd-icons` (Nix `extraPackages`), running `nerd-icons-install-fonts`,
      and setting `dashboard-set-heading-icons`/`dashboard-set-file-icons` to
      `t` (both default to `nil`). Currently the dashboard runs icon-free.
- [ ] **Treemacs extensions** — investigate further optional Treemacs
      extensions and built-in modes.
- [ ] **Persistent files and buffers navigator** — explore a file-tree-like
      sidebar for related Emacs objects. Prefer retaining Treemacs for
      workspace-scoped project files and adding `ibuffer-sidebar` for open
      buffers, filtered with `tabspaces--local-buffer-p`; compare placing them
      on opposite sides, stacking them, or toggling both views in the same
      location. Also evaluate `dired-sidebar` + `ibuffer-sidebar` as a more
      Emacs-native pairing and `sidebar.el` as a single pane that switches
      between files and buffers. A permanent Consult/Vertico session is not the
      goal because completion sessions necessarily exit after selection.
- [ ] **Treemacs refresh** — verify that the default
      `treemacs-filewatch-mode` keeps the tree current on macOS. Consider a
      shorter `treemacs-file-event-delay`; add a periodic idle refresh only if
      the `kqueue` backend proves unreliable, since full timed refreshes
      duplicate file watching and perform unnecessary filesystem work.
- [ ] **elisp-autofmt options** — explore its config (line length, etc.) and
      whether a `.elisp-autofmt` file is wanted; currently `on-save-p` is
      `'always`.
- [ ] **Lockfiles / auto-save** — backups are disabled
      (`make-backup-files nil`). Decide on `create-lockfiles` (`.#file`) and
      auto-save (`#file#`) too.
- [ ] **menu-bar** — currently keeping the macOS native menu bar; revisit if not
      wanted.
- [ ] **eat `eat-term-name` set to `xterm-256color`** — eat defaults
      `eat-term-name` to `eat-truecolor`, but the Nix `eat` package ships that
      terminfo entry compiled by Nix's ncurses 6 in the 32-bit extended-number
      format, which Apple's ancient system ncurses (used by `/usr/bin/top`,
      system `vi`, etc.) can't read — giving
      `Error opening terminal:     eat-truecolor`. Worked around by setting
      `(eat-term-name "xterm-256color")` (a type both Apple's and Nix's terminfo
      databases know), at the cost of losing eat's `Tc` truecolor advertisement
      (programs fall back to a 256-colour palette). Revisit if 24-bit colour
      matters: either use Nix-built curses tools (e.g. `htop`) instead of
      Apple's, or recompile eat's terminfo in legacy 16-bit format into a path
      Apple reads (fiddly — Nix `tic` emits 32-bit). Amp itself is unaffected
      (it emits raw ANSI, no terminfo lookup).
- [ ] **Amp in vterm — choppy animations** — Amp's spinner/animations render
      jerkily in `vterm` compared to a native terminal (e.g. Ghostty). This is a
      vterm/Emacs redisplay limitation, not an Amp setting: `amp --help` shows
      the only animation control is `amp.terminal.animation` (default `true`,
      equivalently `NO_ANIMATION=1`), which just turns animation off rather than
      smoothing it. `vterm-timer-delay` (lowered to `0.01`/`nil`) is the main
      Emacs-side lever and didn't fully fix it; the `libgterm`/`emacs-libgterm`
      route was investigated and abandoned (needs Zig + a Ghostty build, glyph
      issues, prototype-level). Practical stance: use vterm for convenience and
      Ghostty for a polished TUI. Option if the half-rendered spinners are
      distracting: set `NO_ANIMATION=1` in the Emacs/vterm environment for a
      clean static display (trades animation for stability).

## PDF keynav improvements

- [ ] **Evil text-object selections** — add PDF equivalents of `viw`, `vis` and
      `vip` using pdf-keynav's existing word, sentence and paragraph selection
      commands.
- [ ] **Exchange PDF selection endpoints** — bind `o` during an emulated visual
      selection to `pdf-keynav-exchange-point-and-mark`.
- [ ] **PDF visual-state indicator** — show `PDF VISUAL` in the mode line or
      `mini-echo` while a pdf-keynav selection is active, since Evil itself
      remains in normal state.
- [ ] **More Evil-like `v` behaviour** — make the initial `v` select the current
      character so that an immediate `y` is not empty, and define consistent
      behaviour for a repeated `v`.
- [ ] **Restore the previous PDF selection** — implement `gv` by retaining the
      previous pdf-keynav point and mark.
- [ ] **Improve PDF yanks** — report the number of copied characters, update
      Evil's unnamed register as well as the Emacs kill ring, and verify macOS
      clipboard integration.
- [ ] **Toggle PDF cursor style** — add a convenient binding, such as `zc`, to
      switch between the rendered character cursor and the faster mouse-pointer
      cursor.
- [ ] **Reduce rendered-cursor latency** — investigate suppressing page renders
      during repeated movement and rendering the cursor after a short idle
      delay, without reintroducing cursor or selection flashing.

## Housekeeping

- [ ] Ensure every elisp file has the `lexical-binding: t` header.
- [ ] Keep docstrings checkdoc-clean (first line a sentence, no indented
      continuation lines, `` `symbol' `` quoting).
- [ ] Grow the `nix-paths.el` bridge as more store paths are needed (R, language
      servers, formatters).

## Possible ports from the old config (lower priority)

- [x] `pdf-tools` for PDF viewing.
- [ ] `elm-mode` (Elm is used elsewhere in the dotfiles).
- [ ] `term` with `s-v` → `term-paste`.
- [ ] Snippets (e.g. `yasnippet`).
