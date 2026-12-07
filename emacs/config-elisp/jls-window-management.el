;;; jls-window-management.el --- Leader keys and window splits -*- lexical-binding: t; -*-

;;; Commentary:
;; Window and tab bindings for full editor sessions.  Space is a leader in
;; Evil's normal and motion states; Vim-inspired position commands create
;; windows or tabs and then choose the kind of buffer to open.

;;; Code:

(require 'avy)
(require 'cl-lib)
(require 'evil)
(require 'seq)

(declare-function ace-window "ace-window" (&optional arg))
(declare-function agent-shell-pi-start-agent "agent-shell-pi" ())
(declare-function avy-read "avy" (tree display-function cleanup-function))
(declare-function avy-tree "avy" (candidates keys))
(declare-function consult--buffer-pair "consult" (buffer))
(declare-function consult--buffer-state "consult" ())
(declare-function consult--read "consult" (table &rest options))
(declare-function consult-buffer "consult" (&optional sources))
(declare-function consult-line "consult" (&optional initial start))
(declare-function jls/consult-project-root "jls-projects" (may-prompt))
(declare-function jls/consult-project-buffer "jls-projects" ())
(declare-function jls/consult-project-file "jls-projects" ())
(declare-function jls/consult-popup "jls-projects" ())
(declare-function jls/popper-toggle-type-in-place
                  "jls-projects" (&optional buffer))
(declare-function jls/magit "jls-magit" ())
(declare-function jls/open-grease "jls-grease" ())
(declare-function jls/gptel-rename-buffer
                  "jls-gptel-rename-buffer" ())
(declare-function jls/rename-buffer-manually "jls-core" ())
(declare-function jls/treefmt-buffer "jls-formatting" ())
(declare-function tabgo--select-tab-line "tabgo" (tabline))
(declare-function popper-cycle "popper" (&optional num))
(declare-function popper-kill-latest-popup "popper" ())
(declare-function popper-toggle "popper" (&optional arg))
(declare-function dired "dired" (dirname &optional switches))
(declare-function eat "eat" (&optional program arg))
(declare-function eshell "esh-mode" (&optional arg))
(declare-function vterm "vterm" (&optional arg))

(defvar aw-dispatch-alist)
(defvar aw-ignore-on)
(defvar aw-make-frame-char)
(defvar help-window-select)
(defvar avy-dispatch-alist)
(defvar avy-keys)
(defvar consult-source-buffer)

;; `tab-line-mode' derives its tabs from each window's buffer history rather
;; than maintaining independent tab objects.  Remove incidental buffers from
;; both histories so they do not become tabs merely because Emacs displayed
;; them while setting up a window.
(defun jls/remove-buffer-from-window-history (window buffer)
  "Remove BUFFER from WINDOW's buffer and tab history."
  (when (and (window-live-p window)
             (not (eq buffer (window-buffer window))))
    (set-window-prev-buffers
     window (assq-delete-all buffer (window-prev-buffers window)))
    (set-window-next-buffers
     window (delq buffer (window-next-buffers window)))
    (set-window-parameter
     window
     'tab-line-buffers
     (delq buffer (window-parameter window 'tab-line-buffers)))
    (set-window-parameter window 'tab-line-cache nil)
    (force-mode-line-update)))

(defun jls/reset-current-window-buffer-history ()
  "Keep only the current buffer in the selected window's history."
  (let ((window (selected-window))
        (buffer (current-buffer)))
    (set-window-prev-buffers window nil)
    (set-window-next-buffers window nil)
    (set-window-parameter window 'tab-line-buffers (list buffer))
    (set-window-parameter window 'tab-line-cache nil)
    (force-mode-line-update)))

;; Emacs shows `*scratch*' before Dashboard replaces it during startup.  Reset
;; the window history afterwards so `*scratch*' remains available globally but
;; does not appear as a tab that the user never opened.
(add-hook
 'dashboard-after-initialize-hook
 #'jls/reset-current-window-buffer-history)

(defun jls/split-window-and-open (side opener)
  "Split the selected window on SIDE and call OPENER in the new window."
  (let ((inherited-buffer (current-buffer))
        (new-window (split-window nil nil side)))
    ;; A split initially displays the original window's buffer.  Let OPENER use
    ;; that buffer's context (notably `default-directory'), then remove the
    ;; inherited buffer unless OPENER deliberately leaves it selected.  The
    ;; cleanup also runs when an interactive opener is quit.
    (select-window new-window)
    (unwind-protect
        (funcall opener)
      (jls/remove-buffer-from-window-history
       new-window inherited-buffer))))

(defun jls/open-in-side-window (side opener)
  "Create a window on frame SIDE and call OPENER in it."
  (let* ((placeholder (generate-new-buffer " *jls-side-window*"))
         (window
          (display-buffer-in-side-window
           placeholder
           `((side . ,side)
             ,@(when (eq side 'right) '((window-width . 54)))))))
    ;; Side windows are dedicated by default.  Temporarily allow OPENER to
    ;; replace the placeholder in this window rather than another one.
    (set-window-dedicated-p window nil)
    (set-window-parameter window 'quit-restore nil)
    (select-window window)
    (unwind-protect
        (funcall opener)
      (when (window-live-p window)
        (set-window-dedicated-p window 'side))
      (when (buffer-live-p placeholder)
        (kill-buffer placeholder)))))

(defun jls/open-new-vterm ()
  "Create and select a new vterm session."
  ;; Without a non-numeric argument, `vterm' reuses its existing buffer.
  ;; Showing one live terminal in differently sized windows can cause its
  ;; process and the windows to repeatedly resize each other and hang Emacs.
  (vterm t))

(defun jls/open-new-eat ()
  "Create and select a new Eat session."
  ;; A non-numeric argument makes Eat generate a fresh buffer rather than
  ;; reusing the default `*eat*' buffer.
  (eat nil t))

(defun jls/open-new-eshell ()
  "Create and select a new Eshell session."
  (eshell t))

(defun jls/open-new-agent ()
  "Start and select a new Pi Agent Shell session."
  (agent-shell-pi-start-agent))

(defun jls/open-dired-here ()
  "Open Dired in the current buffer's directory."
  (dired default-directory))

(defun jls/open-project-dired ()
  "Open Dired at the current project root."
  (if-let ((root (jls/consult-project-root nil)))
      (dired root)
    (user-error "There is no current project")))

(defun jls/open-magit ()
  "Open Magit status for the current project."
  (jls/magit))

(defun jls/open-extended-command ()
  "Choose and invoke an interactive command, as with `M-x'."
  (call-interactively #'execute-extended-command))

(defun jls/open-consult-buffer ()
  "Choose unrestrictedly from all live buffers with Consult."
  ;; `vertico-multiform-mode' dispatches on `this-command'.  This opener is
  ;; reached through wrapper commands, so identify the nested command
  ;; explicitly to apply the `consult-buffer' display settings.  Make a local,
  ;; visible copy of the all-buffer source because the global source is hidden
  ;; in favour of the workspace-local source.
  (let ((this-command 'consult-buffer)
        (consult-source-buffer (copy-sequence consult-source-buffer)))
    (plist-put consult-source-buffer :hidden nil)
    (consult-buffer '(consult-source-buffer))))

(defun jls/open-consult-project-buffer ()
  "Choose a buffer from the current project workspace with Consult."
  (let ((this-command 'consult-buffer))
    (jls/consult-project-buffer)))

(defun jls/read-multiple-choice (prompt choices)
  "Read one of CHOICES using PROMPT, with Escape as an explicit quit key."
  (let ((read-event-function (symbol-function #'read-event)))
    (cl-letf (((symbol-function #'read-event)
               (lambda (&rest arguments)
                 (let ((event (apply read-event-function arguments)))
                   (if (memq event '(escape ?\e))
                       (keyboard-quit)
                     event)))))
      (read-multiple-choice prompt choices))))

(defun jls/read-new-tab-opener ()
  "Prompt for and return the function used to populate a new tab."
  (pcase (car
          (jls/read-multiple-choice
           "New tab contents"
           '((?a "agent" "Start a new Pi Agent Shell session")
             (?b "project buffer" "Choose a buffer from the current project")
             (?B "buffer" "Choose a buffer with Consult")
             (?d "dired" "Open Dired at the current project root")
             (?e "eshell" "Create a new Eshell session")
             (?f "project file" "Choose a file from the current project")
             (?g "grease" "Edit the current project directory with Grease")
             (?m "magit" "Open Magit status for the current project")
             (?t "eat" "Create a new Eat session")
             (?v "vterm" "Create a new vterm session")
             (?x "command" "Choose any interactive command, as with M-x"))))
    (?a #'jls/open-new-agent)
    (?b #'jls/open-consult-project-buffer)
    (?B #'jls/open-consult-buffer)
    (?d #'jls/open-project-dired)
    (?e #'jls/open-new-eshell)
    (?f #'jls/consult-project-file)
    (?g #'jls/open-grease)
    (?m #'jls/open-magit)
    (?t #'jls/open-new-eat)
    (?v #'jls/open-new-vterm)
    (?x #'jls/open-extended-command)))

(defun jls/position-current-tab (anchor placement)
  "Position the current tab relative to ANCHOR according to PLACEMENT."
  (let ((buffer (current-buffer)))
    (unless (eq buffer anchor)
      (let* ((buffers (tab-line-tabs-fixed-window-buffers))
             (buffers (delq buffer (copy-sequence buffers)))
             (anchor-position (seq-position buffers anchor))
             (position
              (pcase placement
                ('start 0)
                ('end (length buffers))
                ('left (or anchor-position 0))
                ('right
                 (if anchor-position
                     (1+ anchor-position)
                   (length buffers)))
                (_ (error "Unknown tab placement: %S" placement))))
             (buffers
              (append
               (seq-take buffers position)
               (list buffer)
               (seq-drop buffers position))))
        (set-window-parameter nil 'tab-line-buffers buffers)
        (set-window-parameter nil 'tab-line-cache nil)
        (force-mode-line-update)))))

(defun jls/add-tab (placement)
  "Add a tab at PLACEMENT and prompt for its contents."
  (let ((anchor (current-buffer))
        (opener (jls/read-new-tab-opener))
        (window (selected-window))
        (dedicated (window-dedicated-p)))
    ;; Initialise the stable tab order before OPENER changes the buffer.
    (tab-line-tabs-fixed-window-buffers)
    ;; Side windows are dedicated, which prevents display actions such as
    ;; Magit's same-window action from using them.  Temporarily permit the
    ;; opener to replace the buffer, then preserve the side-window dedication.
    (set-window-dedicated-p window nil)
    (unwind-protect
        (funcall opener)
      (when (window-live-p window)
        (with-selected-window window
          (jls/position-current-tab anchor placement))
        (set-window-dedicated-p window dedicated)))))

(defun jls/add-tab-left ()
  "Add and select a tab to the left of the current tab."
  (interactive)
  (jls/add-tab 'left))

(defun jls/add-tab-right ()
  "Add and select a tab to the right of the current tab."
  (interactive)
  (jls/add-tab 'right))

(defun jls/add-tab-start ()
  "Add and select a tab at the start of the tab line."
  (interactive)
  (jls/add-tab 'start))

(defun jls/add-tab-end ()
  "Add and select a tab at the end of the tab line."
  (interactive)
  (jls/add-tab 'end))

(defun jls/close-current-tab ()
  "Close the current tab by burying its buffer."
  (interactive)
  (bury-buffer)
  (force-mode-line-update))

(defun jls/consult-window-tab ()
  "Choose and preview a tab from the selected window with Consult."
  (interactive)
  (let ((candidates
         (mapcar
          #'consult--buffer-pair
          (tab-line-tabs-fixed-window-buffers))))
    (consult--read
     candidates
     :prompt "Tab: "
     :category 'buffer
     :require-match t
     :history 'buffer-name-history
     :sort nil
     :state (consult--buffer-state)
     :preview-key 'any)))

(defun jls/set-window-tab-line-visibility (window &optional show-single)
  "Show WINDOW's tab line when it has multiple tabs or SHOW-SINGLE is non-nil."
  (when (window-live-p window)
    (with-selected-window window
      (set-window-parameter
       window
       'tab-line-format
       (if (or show-single
               (> (length (funcall tab-line-tabs-function)) 1))
           nil
         'none))
      (set-window-parameter window 'tab-line-cache nil))))

(defun jls/update-frame-tab-line-visibility (frame)
  "Update tab-line visibility for every ordinary window on FRAME."
  (dolist (window (window-list frame 'no-minibuffer))
    (jls/set-window-tab-line-visibility window)))

(defun jls/call-with-selected-window-undedicated (function &rest arguments)
  "Call FUNCTION with ARGUMENTS after temporarily undedicating its window."
  (let* ((window (selected-window))
         (dedicated (window-dedicated-p window)))
    (unwind-protect
        (progn
          (set-window-dedicated-p window nil)
          (apply function arguments))
      (when (window-live-p window)
        (set-window-dedicated-p window dedicated)))))

(defun jls/tab-line-select-buffer-in-dedicated-window
    (function buffer &optional window)
  "Call tab-selection FUNCTION for BUFFER after undedicating WINDOW."
  (let* ((window (or window (selected-window)))
         (dedicated (window-dedicated-p window)))
    (unwind-protect
        (progn
          (set-window-dedicated-p window nil)
          (funcall function buffer window))
      (when (window-live-p window)
        (set-window-dedicated-p window dedicated)))))

(use-package
 tab-line
 :ensure nil
 :bind
 (("M-s-<left>" . tab-line-switch-to-prev-tab)
  ("M-s-<right>" . tab-line-switch-to-next-tab))
 :custom
 (tab-line-tabs-function #'tab-line-tabs-fixed-window-buffers)
 ;; This is already the default, but keep wrap-around explicit and intentional.
 (tab-line-switch-cycling t)
 :config
 (global-tab-line-mode 1)
 ;; Dedicated side windows normally refuse to switch buffers, including their
 ;; own tab-line buffers.  Relax dedication only while selecting such a tab.
 (advice-add
  #'tab-line-select-tab-buffer
  :around #'jls/tab-line-select-buffer-in-dedicated-window)
 (advice-add
  #'tab-line-switch-to-prev-tab
  :around #'jls/call-with-selected-window-undedicated)
 (advice-add
  #'tab-line-switch-to-next-tab
  :around #'jls/call-with-selected-window-undedicated)
 (add-hook
  'window-state-change-functions
  #'jls/update-frame-tab-line-visibility
  90)
 (dolist (frame (frame-list))
   (jls/update-frame-tab-line-visibility frame)))

(use-package
 tabgo
 :ensure nil
 :demand t
 :config
 (advice-add
  #'tabgo--select-tab-line
  :around #'jls/call-with-selected-window-undedicated))

(defun jls/tabgo-frame ()
  "Select a tab from any window in the frame using Avy-style hints."
  (interactive)
  (let ((windows (window-list nil 'no-minibuffer))
        (old-format tab-line-tab-name-format-function)
        entries
        paths)
    (dolist (window windows)
      (with-selected-window window
        (dolist (tab (funcall tab-line-tabs-function))
          (push (list window tab) entries))))
    (setq entries (nreverse entries))
    (cl-labels
        ((refresh (show-single)
           (dolist (window windows)
             (jls/set-window-tab-line-visibility window show-single))
           (force-mode-line-update t)))
      (let ((avy-dispatch-alist nil)
            (tab-line-tab-name-format-function
             (lambda (tab tabs)
               (let* ((window (selected-window))
                      (entry
                       (seq-find
                        (lambda (candidate)
                          (and (eq window (caar candidate))
                               (equal tab (cadar candidate))))
                        paths))
                      (formatted (funcall old-format tab tabs)))
                 (if entry
                     (concat
                      (propertize
                       (apply #'string (reverse (cdr entry)))
                       'face 'tabgo-face)
                      (if (> (length formatted) 0)
                          (substring formatted 1)
                        formatted))
                   formatted)))))
        (unwind-protect
            (when-let
                ((selected
                  (avy-read
                   (avy-tree entries avy-keys)
                   (lambda (path entry)
                     (push (cons entry path) paths)
                     (refresh t))
                   (lambda ()
                     (setq paths nil)
                     (refresh t)))))
              (when (windowp (car-safe selected))
                (select-window (car selected))
                (tabgo--select-tab-line (cadr selected))))
          (setq paths nil)
          (refresh nil))))))

(defun jls/split-agent-left ()
  "Start a new Pi Agent Shell session in a window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-new-agent))

(defun jls/split-agent-below ()
  "Start a new Pi Agent Shell session in a window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-new-agent))

(defun jls/split-agent-above ()
  "Start a new Pi Agent Shell session in a window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-new-agent))

(defun jls/split-agent-right ()
  "Start a new Pi Agent Shell session in a window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-new-agent))

(defun jls/split-vterm-left ()
  "Open a new vterm in a window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-new-vterm))

(defun jls/split-vterm-below ()
  "Open a new vterm in a window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-new-vterm))

(defun jls/split-vterm-above ()
  "Open a new vterm in a window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-new-vterm))

(defun jls/split-vterm-right ()
  "Open a new vterm in a window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-new-vterm))

(defun jls/split-eat-left ()
  "Open a new Eat session in a window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-new-eat))

(defun jls/split-eat-below ()
  "Open a new Eat session in a window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-new-eat))

(defun jls/split-eat-above ()
  "Open a new Eat session in a window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-new-eat))

(defun jls/split-eat-right ()
  "Open a new Eat session in a window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-new-eat))

(defun jls/split-eshell-left ()
  "Open a new Eshell session in a window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-new-eshell))

(defun jls/split-eshell-below ()
  "Open a new Eshell session in a window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-new-eshell))

(defun jls/split-eshell-above ()
  "Open a new Eshell session in a window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-new-eshell))

(defun jls/split-eshell-right ()
  "Open a new Eshell session in a window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-new-eshell))

(defun jls/split-dired-left ()
  "Open Dired in a window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-dired-here))

(defun jls/split-dired-below ()
  "Open Dired in a window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-dired-here))

(defun jls/split-dired-above ()
  "Open Dired in a window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-dired-here))

(defun jls/split-dired-right ()
  "Open Dired in a window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-dired-here))

(defun jls/split-grease-left ()
  "Open Grease in a window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-grease))

(defun jls/split-grease-below ()
  "Open Grease in a window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-grease))

(defun jls/split-grease-above ()
  "Open Grease in a window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-grease))

(defun jls/split-grease-right ()
  "Open Grease in a window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-grease))

(defun jls/split-magit-left ()
  "Open Magit status in a window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-magit))

(defun jls/split-magit-below ()
  "Open Magit status in a window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-magit))

(defun jls/split-magit-above ()
  "Open Magit status in a window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-magit))

(defun jls/split-magit-right ()
  "Open Magit status in a window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-magit))

(defun jls/split-consult-buffer-left ()
  "Choose a buffer for a new window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-consult-buffer))

(defun jls/split-consult-buffer-below ()
  "Choose a buffer for a new window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-consult-buffer))

(defun jls/split-consult-buffer-above ()
  "Choose a buffer for a new window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-consult-buffer))

(defun jls/split-consult-buffer-right ()
  "Choose a buffer for a new window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-consult-buffer))

(defun jls/split-project-file-left ()
  "Choose a project file for a new window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/consult-project-file))

(defun jls/split-project-file-below ()
  "Choose a project file for a new window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/consult-project-file))

(defun jls/split-project-file-above ()
  "Choose a project file for a new window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/consult-project-file))

(defun jls/split-project-file-right ()
  "Choose a project file for a new window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/consult-project-file))

(defun jls/split-project-buffer-left ()
  "Choose a project buffer for a new window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-consult-project-buffer))

(defun jls/split-project-buffer-below ()
  "Choose a project buffer for a new window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-consult-project-buffer))

(defun jls/split-project-buffer-above ()
  "Choose a project buffer for a new window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-consult-project-buffer))

(defun jls/split-project-buffer-right ()
  "Choose a project buffer for a new window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-consult-project-buffer))

(defun jls/split-command-left ()
  "Choose a command to run in a new window to the left."
  (interactive)
  (jls/split-window-and-open 'left #'jls/open-extended-command))

(defun jls/split-command-below ()
  "Choose a command to run in a new window below."
  (interactive)
  (jls/split-window-and-open 'below #'jls/open-extended-command))

(defun jls/split-command-above ()
  "Choose a command to run in a new window above."
  (interactive)
  (jls/split-window-and-open 'above #'jls/open-extended-command))

(defun jls/split-command-right ()
  "Choose a command to run in a new window to the right."
  (interactive)
  (jls/split-window-and-open 'right #'jls/open-extended-command))

(defun jls/side-agent-left ()
  "Start a new Pi Agent Shell session in a left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-new-agent))

(defun jls/side-agent-right ()
  "Start a new Pi Agent Shell session in a right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-new-agent))

(defun jls/side-consult-buffer-left ()
  "Choose a buffer for a new left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-consult-buffer))

(defun jls/side-dired-left ()
  "Open Dired in a new left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-dired-here))

(defun jls/side-eat-left ()
  "Open a new Eat session in a left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-new-eat))

(defun jls/side-eshell-left ()
  "Open a new Eshell session in a left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-new-eshell))

(defun jls/side-vterm-left ()
  "Open a new vterm session in a left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-new-vterm))

(defun jls/side-consult-buffer-right ()
  "Choose a buffer for a new right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-consult-buffer))

(defun jls/side-project-file-left ()
  "Choose a project file for a new left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/consult-project-file))

(defun jls/side-project-file-right ()
  "Choose a project file for a new right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/consult-project-file))

(defun jls/side-project-buffer-left ()
  "Choose a project buffer for a new left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-consult-project-buffer))

(defun jls/side-project-buffer-right ()
  "Choose a project buffer for a new right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-consult-project-buffer))

(defun jls/side-dired-right ()
  "Open Dired in a new right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-dired-here))

(defun jls/side-grease-left ()
  "Open Grease in a new left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-grease))

(defun jls/side-grease-right ()
  "Open Grease in a new right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-grease))

(defun jls/side-eat-right ()
  "Open a new Eat session in a right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-new-eat))

(defun jls/side-eshell-right ()
  "Open a new Eshell session in a right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-new-eshell))

(defun jls/side-vterm-right ()
  "Open a new vterm session in a right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-new-vterm))

(defun jls/side-magit-left ()
  "Open Magit status in a new left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-magit))

(defun jls/side-magit-right ()
  "Open Magit status in a new right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-magit))

(defun jls/side-command-left ()
  "Choose a command to run in a new left side window."
  (interactive)
  (jls/open-in-side-window 'left #'jls/open-extended-command))

(defun jls/side-command-right ()
  "Choose a command to run in a new right side window."
  (interactive)
  (jls/open-in-side-window 'right #'jls/open-extended-command))

(defun jls/call-help-in-right-side-window (command)
  "Call interactive help COMMAND and show its output on the right."
  ;; Prompt before changing windows so defaults such as the symbol at point
  ;; come from the original buffer.  Vertico, Orderless, and Marginalia still
  ;; enhance COMMAND's ordinary `completing-read' prompt.
  (let ((display-buffer-overriding-action
         '((display-buffer-in-side-window)
           (side . right)
           (window-width . 54)))
        (help-window-select t))
    (call-interactively command)))

(defun jls/side-helpful-at-point-right ()
  "Describe the symbol at point with Helpful in a right side window."
  (interactive)
  (jls/call-help-in-right-side-window #'helpful-at-point))

(defun jls/side-describe-command-right ()
  "Choose a command and describe it with Helpful on the right."
  (interactive)
  (jls/call-help-in-right-side-window #'helpful-command))

(defun jls/side-describe-face-right ()
  "Choose a face and describe it in a right side window."
  (interactive)
  (jls/call-help-in-right-side-window #'describe-face))

(defun jls/side-describe-function-right ()
  "Choose a callable and describe it with Helpful on the right."
  (interactive)
  (jls/call-help-in-right-side-window #'helpful-callable))

(defun jls/side-describe-key-right ()
  "Read a key and describe it with Helpful on the right."
  (interactive)
  (jls/call-help-in-right-side-window #'helpful-key))

(defun jls/side-describe-mode-right ()
  "Describe the current modes in a right side window."
  (interactive)
  (jls/call-help-in-right-side-window #'describe-mode))

(defun jls/side-describe-package-right ()
  "Choose a package and describe it in a right side window."
  (interactive)
  (jls/call-help-in-right-side-window #'describe-package))

(defun jls/side-describe-symbol-right ()
  "Choose a symbol and describe it in a right side window."
  (interactive)
  (jls/call-help-in-right-side-window #'describe-symbol))

(defun jls/side-describe-variable-right ()
  "Choose a variable and describe it with Helpful on the right."
  (interactive)
  (jls/call-help-in-right-side-window #'helpful-variable))

(defvar-keymap jls/split-left-map
  "a"
  #'jls/split-agent-left
  "b"
  #'jls/split-project-buffer-left
  "B"
  #'jls/split-consult-buffer-left
  "d"
  #'jls/split-dired-left
  "e"
  #'jls/split-eshell-left
  "f"
  #'jls/split-project-file-left
  "g"
  #'jls/split-grease-left
  "m"
  #'jls/split-magit-left
  "t"
  #'jls/split-eat-left
  "v"
  #'jls/split-vterm-left
  "x"
  #'jls/split-command-left)
(defvar-keymap jls/split-below-map
  "a"
  #'jls/split-agent-below
  "b"
  #'jls/split-project-buffer-below
  "B"
  #'jls/split-consult-buffer-below
  "d"
  #'jls/split-dired-below
  "e"
  #'jls/split-eshell-below
  "f"
  #'jls/split-project-file-below
  "g"
  #'jls/split-grease-below
  "m"
  #'jls/split-magit-below
  "t"
  #'jls/split-eat-below
  "v"
  #'jls/split-vterm-below
  "x"
  #'jls/split-command-below)
(defvar-keymap jls/split-above-map
  "a"
  #'jls/split-agent-above
  "b"
  #'jls/split-project-buffer-above
  "B"
  #'jls/split-consult-buffer-above
  "d"
  #'jls/split-dired-above
  "e"
  #'jls/split-eshell-above
  "f"
  #'jls/split-project-file-above
  "g"
  #'jls/split-grease-above
  "m"
  #'jls/split-magit-above
  "t"
  #'jls/split-eat-above
  "v"
  #'jls/split-vterm-above
  "x"
  #'jls/split-command-above)
(defvar-keymap jls/split-right-map
  "a"
  #'jls/split-agent-right
  "b"
  #'jls/split-project-buffer-right
  "B"
  #'jls/split-consult-buffer-right
  "d"
  #'jls/split-dired-right
  "e"
  #'jls/split-eshell-right
  "f"
  #'jls/split-project-file-right
  "g"
  #'jls/split-grease-right
  "m"
  #'jls/split-magit-right
  "t"
  #'jls/split-eat-right
  "v"
  #'jls/split-vterm-right
  "x"
  #'jls/split-command-right)

(defvar-keymap jls/side-left-map
  "a"
  #'jls/side-agent-left
  "b"
  #'jls/side-project-buffer-left
  "B"
  #'jls/side-consult-buffer-left
  "d"
  #'jls/side-dired-left
  "e"
  #'jls/side-eshell-left
  "f"
  #'jls/side-project-file-left
  "g"
  #'jls/side-grease-left
  "m"
  #'jls/side-magit-left
  "t"
  #'jls/side-eat-left
  "v"
  #'jls/side-vterm-left
  "x"
  #'jls/side-command-left)
(defvar-keymap jls/side-help-map
  "a"
  #'jls/side-helpful-at-point-right
  "c"
  #'jls/side-describe-command-right
  "F"
  #'jls/side-describe-face-right
  "f"
  #'jls/side-describe-function-right
  "k"
  #'jls/side-describe-key-right
  "m"
  #'jls/side-describe-mode-right
  "p"
  #'jls/side-describe-package-right
  "s"
  #'jls/side-describe-symbol-right
  "v"
  #'jls/side-describe-variable-right)

(defvar-keymap jls/side-right-map
  "a"
  #'jls/side-agent-right
  "b"
  #'jls/side-project-buffer-right
  "B"
  #'jls/side-consult-buffer-right
  "d"
  #'jls/side-dired-right
  "e"
  #'jls/side-eshell-right
  "f"
  #'jls/side-project-file-right
  "g"
  #'jls/side-grease-right
  "h"
  jls/side-help-map
  "m"
  #'jls/side-magit-right
  "t"
  #'jls/side-eat-right
  "v"
  #'jls/side-vterm-right
  "x"
  #'jls/side-command-right)

(use-package
 ace-window
 :ensure nil
 :commands ace-window
 :custom
 (aw-keys avy-keys)
 (aw-leading-char-style 'path)
 (aw-scope 'visible)
 ;; Show labels whenever there is a choice instead of silently behaving like
 ;; `other-window' when only two windows are visible.
 (aw-dispatch-when-more-than 1)
 :custom-face
 (aw-leading-char-face
  ((t
    (:inherit
     error
     :weight bold
     :height 2.5
     :inverse-video t
     :box (:line-width 2))))))

(defun jls/visual-select-window ()
  "Select and go to a window visually without offering other actions."
  (interactive)
  (let ((aw-dispatch-alist nil)
        (aw-ignore-on nil)
        (aw-make-frame-char nil)
        (ignore-window-parameters t))
    (ace-window 1)))

(defun jls/close-current-window ()
  "Delete the selected window when it can be safely deleted."
  (interactive)
  (if (eq (window-deletable-p) t)
      (delete-window)
    (message "The current window cannot be deleted")))

(defvar jls/move-buffer-map)

(defvar jls/move-buffer-window-change-handler nil
  "Function notified when the buffer-moving map selects a new window.")

(defvar jls/move-buffer-exit-function nil
  "Function which deactivates the buffer-moving transient map.")

(defun jls/deactivate-move-buffer-map ()
  "Deactivate the buffer-moving transient map and its window tracking."
  (when-let ((exit-function jls/move-buffer-exit-function))
    (setq jls/move-buffer-exit-function nil)
    (funcall exit-function))
  (when (eq overriding-terminal-local-map jls/move-buffer-map)
    (setq overriding-terminal-local-map nil)))

(defun jls/quit-move-buffer-map ()
  "Quit the buffer-moving transient map."
  (interactive)
  (jls/deactivate-move-buffer-map)
  (keyboard-quit))

(defun jls/move-buffer-in-direction (direction)
  "Move the current buffer to the adjacent window in DIRECTION.
Keep the destination's buffers as tabs and show another tab in the source
window.  When the source has no other tab, show `other-buffer' there instead."
  (let* ((source (selected-window))
         (buffer (current-buffer))
         (destination (window-in-direction direction source))
         (source-tabs (tab-line-tabs-fixed-window-buffers)))
    (cond
     ((not (window-live-p destination))
      (message "There is no window %s of this one" direction))
     ((window-dedicated-p destination)
      (message "The window %s of this one is dedicated" direction))
     (t
      (let* ((source-position (seq-position source-tabs buffer))
             (source-tabs (delq buffer (copy-sequence source-tabs)))
             (replacement
              (or (nth
                   (min (or source-position 0)
                        (1- (length source-tabs)))
                   source-tabs)
                  (other-buffer buffer t)))
             (destination-tabs
              (with-selected-window destination
                (tab-line-tabs-fixed-window-buffers))))
        (set-window-parameter source 'tab-line-buffers source-tabs)
        (set-window-buffer source replacement)
        (jls/remove-buffer-from-window-history source buffer)
        (set-window-buffer destination buffer)
        (set-window-parameter
         destination 'tab-line-buffers
         (append
          (delq
           buffer (copy-sequence destination-tabs))
          (list buffer)))
        (set-window-parameter destination 'tab-line-cache nil)
        (select-window destination)
        (when jls/move-buffer-window-change-handler
          (funcall jls/move-buffer-window-change-handler destination))
        (force-mode-line-update))))))

(defun jls/move-buffer-left ()
  "Move the current buffer to the window on the left."
  (interactive)
  (jls/move-buffer-in-direction 'left))

(defun jls/move-buffer-down ()
  "Move the current buffer to the window below."
  (interactive)
  (jls/move-buffer-in-direction 'below))

(defun jls/move-buffer-up ()
  "Move the current buffer to the window above."
  (interactive)
  (jls/move-buffer-in-direction 'above))

(defun jls/move-buffer-right ()
  "Move the current buffer to the window on the right."
  (interactive)
  (jls/move-buffer-in-direction 'right))

(defvar jls/move-buffer-map
  (let ((map (make-keymap)))
    ;; Keep unrecognised character events from reaching an underlying map.
    (set-char-table-range (cadr map) t #'ignore)
    (keymap-set map "h" #'jls/move-buffer-left)
    (keymap-set map "j" #'jls/move-buffer-down)
    (keymap-set map "k" #'jls/move-buffer-up)
    (keymap-set map "l" #'jls/move-buffer-right)
    (keymap-set map "<escape>" #'jls/quit-move-buffer-map)
    (keymap-set map "ESC" #'jls/quit-move-buffer-map)
    map)
  "Exclusive transient keymap for moving buffers between windows.")

(defun jls/activate-move-buffer-map ()
  "Activate the exclusive directional buffer-moving keymap.
Follow windows selected by its movement commands, but deactivate when another
window is selected by some other command, including a mouse command."
  (interactive)
  (jls/deactivate-move-buffer-map)
  (let ((active-window (selected-window))
        deactivate
        update-active-window
        window-change-monitor)
    (setq update-active-window
          (lambda (window)
            (setq active-window window)
            ;; Selecting the destination changes the current buffer and clears
            ;; the terminal-local override.  Restore this map so the next
            ;; directional key can continue moving the same buffer.
            (setq overriding-terminal-local-map jls/move-buffer-map)))
    (setq window-change-monitor
          (lambda ()
            (unless (eq (selected-window) active-window)
              (jls/deactivate-move-buffer-map))))
    (setq deactivate
          (lambda ()
            (remove-hook 'post-command-hook window-change-monitor)
            (when (eq jls/move-buffer-window-change-handler
                      update-active-window)
              (setq jls/move-buffer-window-change-handler nil))
            (when (eq jls/move-buffer-exit-function deactivate)
              (setq jls/move-buffer-exit-function nil))
            (when (eq overriding-terminal-local-map jls/move-buffer-map)
              (setq overriding-terminal-local-map nil))))
    (setq jls/move-buffer-window-change-handler update-active-window
          jls/move-buffer-exit-function deactivate
          overriding-terminal-local-map jls/move-buffer-map)
    (add-hook 'post-command-hook window-change-monitor))
  (message "Move buffer: h left, j down, k up, l right; ESC quits"))

(defun jls/move-tab-in-direction (direction)
  "Move the current tab one place in DIRECTION within its window."
  (let* ((buffer (current-buffer))
         (tabs (copy-sequence (tab-line-tabs-fixed-window-buffers)))
         (position (seq-position tabs buffer))
         (destination
          (pcase direction
            ('left (and position (1- position)))
            ('right (and position (1+ position)))
            (_ (error "Unknown tab direction: %S" direction)))))
    (if (or (not destination)
            (< destination 0)
            (>= destination (length tabs)))
        (message "The current tab is already at the %s" direction)
      (let ((other-buffer (nth destination tabs)))
        (setcar (nthcdr destination tabs) buffer)
        (setcar (nthcdr position tabs) other-buffer)
        (set-window-parameter nil 'tab-line-buffers tabs)
        (set-window-parameter nil 'tab-line-cache nil)
        (force-mode-line-update)))))

(defun jls/move-tab-left ()
  "Move the current tab one place to the left."
  (interactive)
  (jls/move-tab-in-direction 'left))

(defun jls/move-tab-right ()
  "Move the current tab one place to the right."
  (interactive)
  (jls/move-tab-in-direction 'right))

(defvar jls/move-tab-map
  (let ((map (make-keymap)))
    ;; A full keymap lets unrecognised character events resolve to `ignore'
    ;; here rather than falling through to Evil or another underlying map.
    (set-char-table-range (cadr map) t #'ignore)
    (keymap-set map "h" #'jls/move-tab-left)
    (keymap-set map "l" #'jls/move-tab-right)
    (keymap-set map "<escape>" #'keyboard-quit)
    (keymap-set map "ESC" #'keyboard-quit)
    map)
  "Exclusive transient keymap for moving the current tab within its window.")

(defun jls/activate-move-tab-map ()
  "Activate the exclusive horizontal tab-moving keymap.
Deactivate it when another window is selected, including with the mouse."
  (interactive)
  (let ((origin (selected-window))
        exit-function
        window-change-monitor)
    (setq window-change-monitor
          (lambda ()
            (unless (eq (selected-window) origin)
              (funcall exit-function))))
    ;; Keep the map after otherwise unrecognised events, but use a temporary
    ;; post-command hook to release it immediately after a mouse command selects
    ;; another window.
    (setq exit-function
          (set-transient-map
           jls/move-tab-map
           (lambda () t)
           (lambda ()
             (remove-hook 'post-command-hook window-change-monitor))))
    (add-hook 'post-command-hook window-change-monitor))
  (message "Move tab: h left, l right; ESC quits"))

(defvar-keymap jls/popup-map
  "/"
  #'jls/consult-popup
  "n"
  #'popper-cycle
  "p"
  #'popper-toggle
  "t"
  #'jls/popper-toggle-type-in-place
  "x"
  #'popper-kill-latest-popup)

(defvar-keymap jls/window-tab-map
  "/"
  #'jls/consult-window-tab)

(defvar-keymap jls/window-map
  "i"
  jls/split-left-map
  "a"
  jls/split-right-map
  "I"
  jls/side-left-map
  "A"
  jls/side-right-map
  "o"
  jls/split-below-map
  "O"
  jls/split-above-map
  "h"
  #'windmove-left
  "j"
  #'windmove-down
  "k"
  #'windmove-up
  "l"
  #'windmove-right
  "t"
  jls/window-tab-map
  "/"
  #'jls/visual-select-window
  "x"
  #'jls/close-current-window)

(defvar-keymap jls/tab-map
  "i"
  #'jls/add-tab-left
  "a"
  #'jls/add-tab-right
  "I"
  #'jls/add-tab-start
  "A"
  #'jls/add-tab-end
  "h"
  #'tab-line-switch-to-prev-tab
  "l"
  #'tab-line-switch-to-next-tab
  "m"
  #'jls/activate-move-tab-map
  "/"
  #'jls/tabgo-frame
  "x"
  #'jls/close-current-tab)

(defvar-keymap jls/rename-buffer-map
  "a"
  #'jls/gptel-rename-buffer
  "m"
  #'jls/rename-buffer-manually)

(defvar-keymap jls/buffer-map
  "/"
  #'consult-line
  "f"
  #'jls/treefmt-buffer
  "m"
  #'jls/activate-move-buffer-map
  "n"
  jls/rename-buffer-map
  "x"
  #'kill-current-buffer)

(defvar-keymap jls/leader-map
  "b"
  jls/buffer-map
  "p"
  jls/project-map
  "t"
  jls/tab-map
  "w"
  jls/window-map
  "z"
  jls/popup-map)

;; Escape should abandon a partially entered leader sequence at any depth rather
;; than begin Emacs' Meta prefix.  GUI Emacs reports the Escape function key as
;; <escape>, while terminal Emacs reports the ASCII ESC event, so bind both in
;; every custom prefix map.
(dolist (map
         (list
          jls/leader-map
          jls/buffer-map
          jls/rename-buffer-map
          jls/project-map
          jls/project-tab-map
          jls/window-map
          jls/window-tab-map
          jls/popup-map
          jls/tab-map
          jls/split-left-map
          jls/split-right-map
          jls/split-below-map
          jls/split-above-map
          jls/side-left-map
          jls/side-right-map
          jls/side-help-map))
  (dolist (key '("<escape>" "ESC"))
    (keymap-set map key #'keyboard-quit)))

(evil-define-key '(normal motion) 'global (kbd "SPC") jls/leader-map)

;; Magit normally uses SPC for `magit-diff-show-or-scroll-up', and its
;; overriding Evil map shadows the global leader.  Evil Collection preserves
;; that command on S-SPC, so prefer a consistent SPC leader here.  Revisit this
;; if the original unshifted Magit workflow proves important enough to need a
;; different binding.
(with-eval-after-load 'magit
  (evil-collection-define-key
   'normal 'magit-mode-map (kbd "SPC") jls/leader-map))

(defun jls/dired-bind-leader (&rest _arguments)
  "Make Space open the leader map in Evil's Dired normal state."
  (evil-collection-define-key
   'normal 'dired-mode-map (kbd "SPC") jls/leader-map))

;; Evil Collection deliberately gives Dired a local Space binding, which takes
;; precedence over the global leader.  Reapply the leader after Dired's Evil
;; Collection setup, including when that setup runs after this module loads.
(with-eval-after-load 'evil-collection-dired
  (advice-add
   #'evil-collection-dired-setup
   :after #'jls/dired-bind-leader)
  (jls/dired-bind-leader))

(use-package
 which-key
 :ensure nil
 :init
 ;; Use a compact, theme-aware bottom panel rather than Which Key's rather
 ;; sparse defaults.  Prefixes come first within each column, so the available
 ;; submenus remain easy to scan alongside commands.
 (setq which-key-idle-delay 0.35
       which-key-idle-secondary-delay 0.05
       which-key-sort-order #'which-key-prefix-then-key-order
       which-key-sort-uppercase-first nil
       which-key-add-column-padding 1
       which-key-max-display-columns 4
       which-key-max-description-length 32
       which-key-side-window-max-height 0.33
       which-key-preserve-window-configuration t
       which-key-show-prefix 'left
       which-key-show-remaining-keys t
       which-key-dont-use-unicode nil
       which-key-separator "  →  "
       which-key-prefix-prefix "◦ ")
 (which-key-mode 1)
 :config
 ;; Emphasise the parts a user scans without hard-coding theme colours.
 (set-face-attribute 'which-key-key-face nil :weight 'bold)
 (set-face-attribute
  'which-key-group-description-face nil :weight 'bold)
 (which-key-add-key-based-replacements
  "SPC b"
  "buffer"
  "SPC b /"
  "search lines"
  "SPC b f"
  "format"
  "SPC b m"
  "move"
  "SPC b n"
  "rename"
  "SPC b n a"
  "automatic"
  "SPC b n m"
  "manual"
  "SPC p"
  "project"
  "SPC p /"
  "search"
  "SPC p o"
  "open"
  "SPC p s"
  "switch"
  "SPC p t"
  "tab"
  "SPC p t /"
  "search"
  "SPC p x"
  "close"
  "SPC t"
  "tab"
  "SPC t i"
  "insert left"
  "SPC t a"
  "append right"
  "SPC t I"
  "insert at start"
  "SPC t A"
  "append at end"
  "SPC t h"
  "previous"
  "SPC t l"
  "next"
  "SPC t m"
  "move"
  "SPC t /"
  "select"
  "SPC t x"
  "close"
  "SPC w"
  "window"
  "SPC w /"
  "select"
  "SPC w t"
  "tab"
  "SPC w t /"
  "search"
  "SPC w x"
  "close"
  "SPC w i"
  "insert left"
  "SPC w a"
  "append right"
  "SPC w I"
  "left side"
  "SPC w A"
  "right side"
  "SPC w o"
  "open below"
  "SPC w O"
  "open above"
  "SPC w h"
  "move left"
  "SPC w j"
  "move down"
  "SPC w k"
  "move up"
  "SPC w l"
  "move right")
 (dolist (prefix
          '("SPC w i"
            "SPC w a"
            "SPC w I"
            "SPC w A"
            "SPC w o"
            "SPC w O"))
   ;; The prefix already communicates the destination, so describe only what
   ;; will be opened rather than repeating "left", "right", and so on for
   ;; every entry.
   (which-key-add-key-based-replacements
    (concat prefix " a")
    "agent"
    (concat prefix " b")
    "project buffer"
    (concat prefix " B")
    "any buffer"
    (concat prefix " d")
    "Dired"
    (concat prefix " e")
    "Eshell"
    (concat prefix " f")
    "project file"
    (concat prefix " g")
    "Grease"
    (concat prefix " h")
    "help"
    (concat prefix " m")
    "Magit"
    (concat prefix " t")
    "Eat"
    (concat prefix " v")
    "Vterm"
    (concat prefix " x")
    "run command"))
 (which-key-add-key-based-replacements
  "SPC w A h a"
  "symbol at point"
  "SPC w A h c"
  "interactive command"
  "SPC w A h F"
  "face"
  "SPC w A h f"
  "function or macro"
  "SPC w A h k"
  "key binding"
  "SPC w A h m"
  "current modes"
  "SPC w A h p"
  "package"
  "SPC w A h s"
  "symbol"
  "SPC w A h v"
  "variable"))

(provide 'jls-window-management)
;;; jls-window-management.el ends here
