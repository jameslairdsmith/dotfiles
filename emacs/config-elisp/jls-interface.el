;;; jls-interface.el --- General interactive interface -*- lexical-binding: t; -*-

;;; Commentary:
;; Startup dashboard and minibuffer completion for full editor sessions.

;;; Code:

(require 'vc-git)

(use-package
 nerd-icons
 :ensure nil
 :demand t
 :custom (nerd-icons-font-family "JetBrainsMono Nerd Font Mono"))

(declare-function jls/remove-buffer-from-window-history
                  "jls-window-management" (window buffer))
(declare-function vc-git--symbolic-ref "vc-git" (file))

(defvar jls/default-font-height)

(defun jls/record-font-scale-baseline (&optional frame)
  "Record FRAME's resolved normal font height for the scale indicator."
  (let* ((frame (or frame (selected-frame)))
         (height (face-attribute 'default :height frame 'default)))
    (set-frame-parameter
     frame
     'jls-font-scale-baseline-height
     (if (numberp height) height jls/default-font-height))))

;; Record each frame after `jls/apply-preferred-font' has selected its font.
;; Re-record the initial frame after startup, once its font has been realised by
;; the graphical display backend.
(jls/record-font-scale-baseline)
(add-hook 'after-make-frame-functions #'jls/record-font-scale-baseline 90)
(add-hook 'emacs-startup-hook #'jls/record-font-scale-baseline 90)

(use-package
 dashboard
 :ensure nil
 :demand t
 :custom
 (dashboard-items '((recents . 10) (projects . 5) (bookmarks . 5)))
 (dashboard-center-content t)
 :hook (dashboard-mode . evil-local-mode)
 :config (dashboard-setup-startup-hook))

(use-package
 mini-echo
 :ensure nil
 :custom
 (mini-echo-persistent-rule
  '(:long
    ("evil"
     "major-mode"
     "window-role"
     "shrink-path"
     "project"
     "vcs"
     "flymake"
     "font-scale"
     "buffer-position")
    :short
    ("evil"
     "buffer-name"
     "window-role"
     "vcs"
     "flymake"
     "font-scale"
     "buffer-position")))
 (mini-echo-temporary-rule
  '(:both
    ("input-method"
     "selection-info"
     "narrow"
     "macro"
     "profiler"
     "repeat"
     "blame"
     "text-scale"
     "wgrep"
     "treesit-inspect")))
 ;; Use the configured layout even in modes for which Mini Echo provides a
 ;; separate, much shorter buffer-specific rule (such as Magit and Dired).
 (mini-echo-persistent-function #'ignore)
 (mini-echo-buffer-status-style 'both)
 (mini-echo-separator "  ")
 :custom-face
 ;; Mini Echo's deffaces set literal foregrounds.  Clear those attributes so
 ;; the inherited theme faces supply the colours instead.
 (mini-echo-blue ((t (:foreground unspecified :inherit mode-line-emphasis))))
 (mini-echo-green ((t (:foreground unspecified :inherit success))))
 (mini-echo-yellow ((t (:foreground unspecified :inherit warning))))
 (mini-echo-red ((t (:foreground unspecified :inherit error))))
 (mini-echo-magenta
  ((t (:foreground unspecified :inherit font-lock-function-name-face))))
 (mini-echo-cyan ((t (:foreground unspecified :inherit font-lock-type-face))))
 (mini-echo-gray ((t (:foreground unspecified :inherit shadow))))
 (mini-echo-minibuffer-window ((t (:inherit default))))
 (mini-echo-major-mode ((t (:inherit mode-line-emphasis :weight bold))))
 (mini-echo-project ((t (:inherit mode-line-emphasis))))
 :config
 (mini-echo-define-segment "window-role"
   "Display the selected window's position in the frame layout."
   :fetch
   (let* ((side (window-parameter (selected-window) 'window-side))
          (icon
           (pcase side
             ('left "nf-cod-layout_sidebar_left")
             ('right "nf-cod-layout_sidebar_right")
             ('top "nf-cod-layout_menubar")
             ('bottom "nf-cod-layout_panel")
             (_ "nf-cod-layout_centered")))
          (label (if side (symbol-name side) "Centre")))
     (concat
      (nerd-icons-codicon
       icon :face 'mode-line-emphasis :v-adjust -0.05)
      " " label)))
 (mini-echo-define-segment "project"
   "Display the current project name with a leading slash."
   :update-advice '((vc-refresh-state . :after))
   :fetch
   (when-let* ((project
                (or mini-echo--project-root
                    (mini-echo-update-project-root)))
               ((not (string-empty-p project))))
     (mini-echo-segment--print
      (concat
       "/"
       (file-name-nondirectory (directory-file-name project)))
      'mini-echo-project))
   :update (mini-echo-update-project-root))
 (mini-echo-define-segment "font-scale"
   "Display the default font height relative to its configured size."
   :fetch
   (let* ((frame (selected-frame))
          (height (face-attribute 'default :height frame 'default))
          (height
           (if (numberp height) height jls/default-font-height))
          (baseline
           (or (frame-parameter frame 'jls-font-scale-baseline-height)
               jls/default-font-height))
          (scale (/ (float height) baseline))
          (configured-height (round (* jls/default-font-height scale))))
     (format "%gpt (%d%%)"
             (/ configured-height 10.0)
             (round (* 100 scale)))))
 (mini-echo-define-segment "vcs"
   "Display the current VCS revision, with an icon for a Git branch."
   :fetch
   (let* ((info
           (when (bound-and-true-p vc-mode)
             (mini-echo-segment--extract vc-mode)))
          (branch
           (and default-directory
                (not (file-remote-p default-directory))
                (vc-git--symbolic-ref default-directory))))
     (if branch
         (let ((face
                (or (and info (get-text-property 0 'face info))
                    'mode-line-emphasis)))
           (mini-echo-segment--print
            (concat
             (nerd-icons-octicon
              "nf-oct-git_branch" :face face :v-adjust -0.05)
             (propertize (concat " " branch) 'face face))
            nil
            mini-echo-vcs-max-length))
       (mini-echo-segment--print
        info nil mini-echo-vcs-max-length))))
 (define-key minibuffer-inactive-mode-map [mouse-1] #'ignore)
 (mini-echo-mode 1))

(use-package
 evil-collection
 :ensure nil
 :after (evil dashboard)
 :config (evil-collection-init 'dashboard))

(use-package
 vertico
 :ensure nil
 :demand t
 :config (vertico-mode 1))

(use-package
 marginalia
 :ensure nil
 :demand t
 :config (marginalia-mode 1))

(use-package savehist :ensure nil :init (savehist-mode 1))

(use-package
 helpful
 :ensure nil
 :commands
 (helpful-at-point
  helpful-callable
  helpful-command
  helpful-key
  helpful-variable)
 :custom (helpful-max-buffers 5))

(use-package
 orderless
 :ensure nil
 :custom
 (completion-styles '(orderless basic))
 (completion-category-defaults nil)
 (completion-category-overrides
  '((file (styles orderless partial-completion)))))

(use-package
 vertico-posframe
 :ensure nil
 :after vertico
 :config (vertico-posframe-mode 1))

(use-package
 vertico-quick
 :ensure nil
 :commands vertico-quick-exit)

(use-package
 vertico-buffer
 :ensure nil
 :after vertico
 :commands vertico-buffer-mode
 :custom
 (vertico-buffer-display-action
  '(jls/display-buffer-prefer-right)))

(defun jls/vertico-buffer-tab-name (buffer &optional buffers)
  "Name Vertico's minibuffer BUFFER like its prompt in the tab line.

Use the standard tab name for ordinary buffers.  BUFFERS is the complete tab
list supplied by `tab-line-tab-name-function'."
  (if (minibufferp buffer)
      (replace-regexp-in-string ":? *\\'" "" (minibuffer-prompt))
    (tab-line-tab-name-buffer buffer buffers)))

(defvar-local jls/vertico-buffer-window-dedication nil
  "Window and dedication temporarily replaced by Vertico Buffer.")

(defun jls/vertico-buffer-reset-tab-line ()
  "Remove Vertico Buffer's temporary tab line and restore its window."
  (remove-hook
   'minibuffer-exit-hook #'jls/vertico-buffer-reset-tab-line t)
  (let ((buffer (current-buffer)))
    (dolist (window (window-list))
      (jls/remove-buffer-from-window-history window buffer)))
  (when-let ((state jls/vertico-buffer-window-dedication))
    (when (window-live-p (car state))
      (set-window-dedicated-p (car state) (cdr state))))
  (kill-local-variable 'jls/vertico-buffer-window-dedication)
  (tab-line-mode -1)
  (kill-local-variable 'tab-line-tab-name-function))

(defun jls/vertico-buffer-setup-interface ()
  "Make an active Vertico Buffer look like an ordinary tabbed buffer."
  (when (bound-and-true-p vertico-buffer-mode)
    (face-remap-remove-relative
     '(default . mini-echo-minibuffer-window))
    (setq-local tab-line-tab-name-function #'jls/vertico-buffer-tab-name)
    (tab-line-mode 1)
    (add-hook
     'minibuffer-exit-hook #'jls/vertico-buffer-reset-tab-line 90 t)))

;; Run after Mini Echo adds its minibuffer face remapping.  Vertico Buffer
;; restores its own saved state, while the local exit hook removes the tab line.
(add-hook
 'minibuffer-setup-hook
 #'jls/vertico-buffer-setup-interface
 90)

(defun jls/display-buffer-prefer-right (buffer alist)
  "Display BUFFER in an existing right window or a new right side window.

Prefer the window immediately right of the selected window, including a side
window.  If there is no such window, ask Emacs to create a right side window.
Return nil when neither placement is possible so another display action can
run.  ALIST is the action alist supplied by `display-buffer'."
  (if-let ((window (window-in-direction 'right)))
      (let ((dedicated (window-dedicated-p window)))
        ;; `vertico-buffer-mode' restores the original buffer but clears the
        ;; window's dedication.  Remember it in the minibuffer so the later
        ;; interface cleanup can restore it after Vertico's own exit hook.
        (when dedicated
          (setq-local jls/vertico-buffer-window-dedication
                      (cons window dedicated)))
        (window--display-buffer buffer window 'reuse alist))
    (display-buffer-in-side-window
     buffer
     `((side . right)
       (window-width . 54)
       ,@alist))))

(use-package
 vertico-multiform
 :ensure nil
 :after (vertico vertico-posframe)
 :custom
 (vertico-multiform-commands
  '((consult-buffer
     (:not posframe)
     (:keymap "C-q" vertico-quick-exit))
    (jls/consult-popup posframe)
    (jls/consult-project-tab (:not posframe))
    (jls/consult-window-tab
     buffer
     (:not posframe)
     (vertico-buffer-display-action
      . (display-buffer-use-least-recent-window)))
    (consult-flymake
     buffer
     (:not posframe)
     (vertico-buffer-display-action
      . (display-buffer-in-side-window
         (side . right)
         (window-width . 54))))
    (consult-line buffer (:not posframe))
    (jls/consult-grep-project buffer (:not posframe))))
 :config (vertico-multiform-mode 1))

(defvar jls-fd-program
  (if (boundp 'jls-cdmacs-fd-program)
      jls-cdmacs-fd-program
    "fd")
  "Path to the fd executable used by Consult commands.")

(use-package
 consult
 :ensure nil
 :commands (consult-buffer consult-fd consult-line)
 :custom
 (consult-async-min-input 1)
 (consult-fd-args
  (list jls-fd-program "--full-path --color=never")))

(use-package
 consult-dir
 :ensure nil
 :bind
 (("C-x C-d" . consult-dir)
  :map vertico-map
  ("C-x C-d" . consult-dir)
  ("C-x C-j" . consult-dir-jump-file)))

(provide 'jls-interface)
;;; jls-interface.el ends here
