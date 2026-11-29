;;; jls-bufler.el --- Project-scoped Bufler sidebar -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep a project-scoped Bufler list beside Treemacs in each Tabspaces
;; workspace.  Preserve that shared side window, refresh the list when project
;; buffer membership changes and provide Evil Collection bindings.

;;; Code:

(require 'cl-lib)
(require 'eieio)
(require 'jls-projects)
(require 'nerd-icons)
(require 'seq)

(declare-function bufler-group "bufler" (type &rest args))
(declare-function bufler-list "bufler" (&optional arg))
(declare-function bufler-list-buffer-kill "bufler" (&rest arguments))
(declare-function bufler-list-buffer-save "bufler" (&rest arguments))
(declare-function evil-collection-define-key "evil-collection"
                  (states keymaps &rest bindings))
(declare-function evil-collection-init "evil-collection"
                  (&optional modes))
(declare-function magit-current-section "magit-section" ())
(declare-function magit-section-toggle "magit-section"
                  (&optional hide))
(declare-function nerd-icons-icon-for-buffer "nerd-icons"
                  (&rest arg-overrides))
(declare-function tab-line-select-tab-buffer "tab-line"
                  (buffer &optional window))
(declare-function tab-line-tab-name-buffer "tab-line"
                  (buffer &optional buffers))
(declare-function tabspaces--current-tab-name "tabspaces")
(declare-function tabspaces--local-buffer-p "tabspaces" (buffer))

(defvar bufler-buffer-mode-annotate-preds)
(defvar bufler-column-format-fns)
(defvar bufler-column-name-modified-buffer-sigil)
(defvar bufler-filter-buffer-fns)
(defvar bufler-groups)
(defvar bufler-indent-per-level)
(defvar bufler-list-display-buffer-action)
(defvar bufler-use-cache)

(defvar-local jls/bufler-project-list-p nil
  "Whether this Bufler list is scoped to its Tabspaces project.")

(defvar-local jls/bufler-project-buffer-snapshot nil
  "Project-local buffers present at the last Bufler refresh.")

(defvar jls/bufler-auto-refresh-timer nil
  "Idle timer waiting to refresh the current project's Bufler list.")

(defvar jls/bufler-auto-refreshing-p nil
  "Whether an automatic project Bufler refresh is in progress.")

(defvar jls/bufler-preview-mode)

(defvar-local jls/bufler-preview-window-state nil
  "Saved window state replaced by the current temporary preview.")

(defvar-local jls/bufler-preview-target nil
  "Buffer row most recently handled by Bufler preview mode.")

(defun jls/bufler-buffer-at-point ()
  "Return the Bufler buffer represented by the section at point."
  (when-let ((section (magit-current-section)))
    (let ((value (oref section value)))
      (and (bufferp value) value))))

(defun jls/bufler-find-preview-window ()
  "Return a suitable ordinary window for a temporary Bufler preview."
  (seq-find
   (lambda (window)
     (and (not (eq window (selected-window)))
          (not (window-parameter window 'window-side))
          (not (window-dedicated-p window))))
   (window-list nil 'no-minibuffer)))

(defun jls/bufler-save-preview-window-state (window)
  "Save WINDOW's state before displaying a temporary Bufler preview."
  (list
   :window window
   :buffer (window-buffer window)
   :point (window-point window)
   :start (window-start window)
   :hscroll (window-hscroll window)
   :vscroll (window-vscroll window)
   :previous (copy-tree (window-prev-buffers window))
   :next (copy-sequence (window-next-buffers window))
   :tabs (copy-sequence (window-parameter window 'tab-line-buffers))
   :dedicated (window-dedicated-p window)))

(defun jls/bufler-restore-preview-window ()
  "Restore the window replaced by the current temporary Bufler preview."
  (when-let* ((state jls/bufler-preview-window-state)
              (window (plist-get state :window))
              ((window-live-p window)))
    (let* ((saved-buffer (plist-get state :buffer))
           (buffer
            (if (buffer-live-p saved-buffer)
                saved-buffer
              (other-buffer (window-buffer window) t)))
           (dedicated (plist-get state :dedicated)))
      (set-window-dedicated-p window nil)
      (set-window-buffer window buffer)
      (set-window-prev-buffers window (plist-get state :previous))
      (set-window-next-buffers window (plist-get state :next))
      (set-window-parameter
       window 'tab-line-buffers (plist-get state :tabs))
      (set-window-parameter window 'tab-line-cache nil)
      (when (eq buffer saved-buffer)
        (set-window-point window (plist-get state :point))
        (set-window-start window (plist-get state :start) t)
        (set-window-hscroll window (plist-get state :hscroll))
        (set-window-vscroll window (plist-get state :vscroll)))
      (set-window-dedicated-p window dedicated)))
  (setq
   jls/bufler-preview-window-state nil
   jls/bufler-preview-target nil)
  (force-mode-line-update t))

(defun jls/bufler-preview-update ()
  "Update the temporary preview to match the Bufler row at point."
  (when jls/bufler-preview-mode
    (let ((target (jls/bufler-buffer-at-point)))
      (unless (eq target jls/bufler-preview-target)
        (jls/bufler-restore-preview-window)
        (setq jls/bufler-preview-target target)
        (when (and target (not (get-buffer-window target)))
          (if-let ((window (jls/bufler-find-preview-window)))
              (let ((dedicated (window-dedicated-p window)))
                (setq jls/bufler-preview-window-state
                      (jls/bufler-save-preview-window-state window))
                (set-window-dedicated-p window nil)
                (set-window-buffer window target)
                (set-window-dedicated-p window dedicated))
            (setq jls/bufler-preview-target nil)
            (message
             "There is no ordinary window available for preview")))))))

(defun jls/bufler-preview-finish (&optional keep-preview)
  "Disable Bufler preview mode, restoring unless KEEP-PREVIEW is non-nil."
  (when jls/bufler-preview-mode
    (when keep-preview
      (setq
       jls/bufler-preview-window-state nil
       jls/bufler-preview-target nil))
    (jls/bufler-preview-mode -1)))

(defun jls/bufler-preview-cleanup-unselected (&rest _arguments)
  "Finish previews belonging to Bufler buffers no longer selected or shown."
  (dolist (buffer (buffer-list))
    (when (buffer-local-value 'jls/bufler-preview-mode buffer)
      (with-current-buffer buffer
        (unless (eq (window-buffer (selected-window)) buffer)
          (let* ((state jls/bufler-preview-window-state)
                 (preview-window
                  (and state (plist-get state :window)))
                 (keep-preview
                  (and (window-live-p preview-window)
                       (eq (selected-window) preview-window)
                       (eq
                        (window-buffer preview-window)
                        jls/bufler-preview-target))))
            (jls/bufler-preview-finish keep-preview)))))))

(defun jls/bufler-preview-kill-buffer ()
  "Restore a temporary preview before killing its Bufler buffer."
  (jls/bufler-preview-mode -1))

(define-minor-mode jls/bufler-preview-mode
  "Follow point in Bufler with a temporary preview in an ordinary window."
  :init-value nil
  :lighter
  nil
  (if jls/bufler-preview-mode
      (progn
        (add-hook 'post-command-hook #'jls/bufler-preview-update
                  nil
                  t)
        (add-hook 'kill-buffer-hook #'jls/bufler-preview-kill-buffer
                  nil
                  t)
        (jls/bufler-preview-update))
    (remove-hook 'post-command-hook #'jls/bufler-preview-update t)
    (remove-hook 'kill-buffer-hook #'jls/bufler-preview-kill-buffer t)
    (jls/bufler-restore-preview-window)))

(defun jls/bufler-format-icon-column (buffer _depth)
  "Return a coloured Nerd Icon for BUFFER."
  (with-current-buffer buffer
    (or (nerd-icons-icon-for-buffer :height 0.9 :v-adjust -0.05) "")))

(defun jls/bufler-format-name-column (buffer depth)
  "Return BUFFER's name indented for Bufler group DEPTH."
  (let* ((indentation
          (make-string (* bufler-indent-per-level depth) ?\s))
         (mode-annotation
          (when (cl-some
                 (lambda (predicate)
                   (funcall predicate buffer))
                 bufler-buffer-mode-annotate-preds)
            (propertize (concat
                         (string-remove-suffix
                          "-mode"
                          (symbol-name
                           (buffer-local-value 'major-mode buffer)))
                         " ")
                        'face 'bufler-mode)))
         (buffer-face
          (if (buffer-file-name buffer)
              'bufler-buffer
            'bufler-buffer-special))
         (name (propertize (buffer-name buffer) 'face buffer-face))
         (modified
          (when (and (buffer-file-name buffer)
                     (buffer-modified-p buffer))
            (propertize bufler-column-name-modified-buffer-sigil
                        'face
                        'font-lock-warning-face))))
    (concat indentation mode-annotation name modified)))

(defun jls/bufler-register-columns ()
  "Register the icon and styled name columns used by the sidebar."
  (setq bufler-column-format-fns
        (cons
         (cons "Icon" #'jls/bufler-format-icon-column)
         (cons
          (cons "Name" #'jls/bufler-format-name-column)
          (cl-remove-if
           (lambda (entry)
             (member (car entry) '("Icon" "Name")))
           bufler-column-format-fns)))))

(defun jls/bufler-non-project-buffer-p (buffer)
  "Return non-nil when BUFFER is outside the current Tabspaces project."
  (not (tabspaces--local-buffer-p buffer)))

(defun jls/bufler-project-filter-functions ()
  "Return Bufler's filters extended with the current project scope."
  (cons
   #'jls/bufler-non-project-buffer-p
   (remove
    #'jls/bufler-non-project-buffer-p bufler-filter-buffer-fns)))

(defun jls/bufler-project-buffer-name ()
  "Return the Bufler buffer name for the current project workspace."
  (format "*Bufler:%s*" (tabspaces--current-tab-name)))

(defun jls/bufler-current-project-buffers ()
  "Return the live buffers belonging to the current Tabspaces project."
  (seq-filter #'tabspaces--local-buffer-p (buffer-list)))

(defun jls/bufler-buffer-sets-equal-p (left right)
  "Return non-nil when buffer lists LEFT and RIGHT contain the same buffers."
  (and (= (length left) (length right))
       (cl-every (lambda (buffer) (memq buffer right)) left)))

(defun jls/bufler-record-project-buffer-snapshot ()
  "Record the current project's buffer set in the current Bufler buffer."
  (setq-local jls/bufler-project-buffer-snapshot
              (jls/bufler-current-project-buffers)))

(defun jls/bufler-current-project-list-buffer ()
  "Return the current project's Bufler list buffer, when it exists."
  (and (jls/current-project-root)
       (get-buffer (jls/bufler-project-buffer-name))))

(defun jls/project-bufler-sidebar-window (buffer)
  "Return the current frame's sidebar window assigned to BUFFER."
  (seq-find
   (lambda (window)
     (memq
      buffer (window-parameter window 'jls/project-sidebar-buffers)))
   (window-list nil 'no-minibuffer)))

(defun jls/display-project-bufler-in-sidebar (buffer _alist)
  "Display project Bufler BUFFER only in its assigned sidebar window."
  (if-let ((window (jls/project-bufler-sidebar-window buffer)))
      (let ((dedicated (window-dedicated-p window)))
        (unwind-protect
            (progn
              (set-window-dedicated-p window nil)
              (set-window-buffer window buffer)
              window)
          (when (window-live-p window)
            (set-window-dedicated-p window dedicated))))
    (user-error
     "This Bufler buffer belongs to an inactive project sidebar")))

(defun jls/switch-to-project-bufler-in-sidebar
    (function buffer-or-name &rest arguments)
  "Call FUNCTION for BUFFER-OR-NAME, keeping project Bufler in its sidebar."
  (let ((buffer (get-buffer buffer-or-name)))
    (if (and buffer
             (buffer-local-value 'jls/bufler-project-list-p buffer)
             (not
              (memq
               buffer
               (window-parameter nil 'jls/project-sidebar-buffers))))
        (if-let ((window (jls/project-bufler-sidebar-window buffer)))
            (progn
              (select-window window)
              (tab-line-select-tab-buffer buffer window)
              buffer)
          (user-error
           "This Bufler buffer belongs to an inactive project sidebar"))
      (apply function buffer-or-name arguments))))

(defun jls/bufler-auto-refresh-current-project ()
  "Refresh the current project's Bufler list without displaying it elsewhere."
  (setq jls/bufler-auto-refresh-timer nil)
  (when-let ((buffer (jls/bufler-current-project-list-buffer)))
    (let ((jls/bufler-auto-refreshing-p t)
          (inhibit-message t))
      ;; Bufler unconditionally calls `pop-to-buffer' after rendering.  During
      ;; a background refresh the buffer is already assigned to its sidebar,
      ;; so suppress that display step rather than momentarily opening it in
      ;; the selected ordinary window.
      (cl-letf (((symbol-function #'pop-to-buffer)
                 (lambda (buffer-or-name &rest _arguments)
                   (get-buffer buffer-or-name))))
        (with-current-buffer buffer
          (jls/bufler-run-project-command #'bufler-list))))))

(defun jls/bufler-schedule-auto-refresh ()
  "Schedule Bufler when the current project's buffer membership changes."
  (unless jls/bufler-auto-refreshing-p
    (when-let ((buffer (jls/bufler-current-project-list-buffer)))
      (let ((current (jls/bufler-current-project-buffers))
            (previous
             (buffer-local-value
              'jls/bufler-project-buffer-snapshot buffer)))
        (unless (jls/bufler-buffer-sets-equal-p current previous)
          (when (timerp jls/bufler-auto-refresh-timer)
            (cancel-timer jls/bufler-auto-refresh-timer))
          (setq jls/bufler-auto-refresh-timer
                (run-with-idle-timer
                 0.1
                 nil
                 #'jls/bufler-auto-refresh-current-project)))))))

(defun jls/project-sidebar-tabs ()
  "Return the live buffers assigned to the selected project sidebar."
  (seq-filter
   #'buffer-live-p
   (window-parameter nil 'jls/project-sidebar-buffers)))

(defun jls/project-sidebar-tab-name (buffer buffers)
  "Return a short tab name for project sidebar BUFFER among BUFFERS."
  (pcase (buffer-local-value 'major-mode buffer)
    ('treemacs-mode "Treemacs")
    ('bufler-list-mode "Bufler")
    (_ (tab-line-tab-name-buffer buffer buffers))))

(defun jls/configure-project-sidebar-buffer ()
  "Configure the current buffer to retain the project sidebar tab line."
  (when (derived-mode-p 'bufler-list-mode)
    (setq-local header-line-format nil))
  (setq-local tab-line-tab-name-function
              #'jls/project-sidebar-tab-name)
  (setq-local tab-line-tabs-function #'jls/project-sidebar-tabs)
  (tab-line-mode 1))

(defun jls/bufler-run-project-command (command)
  "Run Bufler COMMAND, preserving project scope when the list has it."
  (when jls/bufler-preview-mode
    (jls/bufler-preview-mode -1))
  (if (not jls/bufler-project-list-p)
      (call-interactively command)
    (let
        ((buffer (current-buffer))
         (name (buffer-name))
         (bufler-filter-buffer-fns
          (jls/bufler-project-filter-functions))
         (bufler-list-display-buffer-action
          '((display-buffer-same-window)))
         ;; The same filter function has different results in each tab, which
         ;; Bufler's cache key cannot distinguish.
         (bufler-use-cache nil))
      ;; Bufler always renders into a buffer literally named `*Bufler*'.
      ;; Temporarily restore that name so refreshes update this project's list
      ;; rather than creating a second, unscoped buffer.
      (rename-buffer "*Bufler*")
      (unwind-protect
          (call-interactively command)
        (when (buffer-live-p buffer)
          (with-current-buffer buffer
            (rename-buffer name)
            (setq-local jls/bufler-project-list-p t)
            ;; `bufler-list' reruns its major mode, clearing buffer-local
            ;; tab-line settings on every refresh.
            (jls/configure-project-sidebar-buffer)
            (jls/bufler-record-project-buffer-snapshot)))))))

(defun jls/bufler-refresh-project ()
  "Refresh the current project-scoped Bufler list."
  (interactive)
  (jls/bufler-run-project-command #'bufler-list))

(defun jls/bufler-kill-project-buffers ()
  "Kill the selected project buffers and refresh their Bufler list."
  (interactive)
  (jls/bufler-run-project-command #'bufler-list-buffer-kill))

(defun jls/bufler-save-project-buffers ()
  "Save the selected project buffers and refresh their Bufler list."
  (interactive)
  (jls/bufler-run-project-command #'bufler-list-buffer-save))

(defun jls/open-project-bufler-tab ()
  "Add a project-scoped Bufler tab to the selected Treemacs window."
  (let*
      ((window (selected-window))
       (treemacs-buffer (current-buffer))
       (dedicated (window-dedicated-p window))
       (bufler-filter-buffer-fns
        (jls/bufler-project-filter-functions))
       (bufler-list-display-buffer-action
        '((display-buffer-same-window)))
       ;; The same filter function has different results in each tab, which
       ;; Bufler's cache key cannot distinguish.
       (bufler-use-cache nil)
       bufler-buffer)
    (set-window-dedicated-p window nil)
    (unwind-protect
        (progn
          (bufler-list)
          ;; `bufler-list' restores the caller's current buffer after displaying
          ;; its list, so retrieve the created buffer by its canonical name.
          (setq bufler-buffer (get-buffer "*Bufler*"))
          (with-current-buffer bufler-buffer
            (rename-buffer (jls/bufler-project-buffer-name))
            (setq-local jls/bufler-project-list-p t)
            (jls/configure-project-sidebar-buffer)
            (jls/bufler-record-project-buffer-snapshot))
          (with-current-buffer treemacs-buffer
            ;; Treemacs does not inherit `global-tab-line-mode', so enable the
            ;; tab line explicitly for this shared sidebar window.
            (jls/configure-project-sidebar-buffer))
          (set-window-buffer window treemacs-buffer)
          (set-window-parameter
           window
           'jls/project-sidebar-buffers
           (list treemacs-buffer bufler-buffer))
          (set-window-parameter
           window
           'tab-line-buffers
           (list treemacs-buffer bufler-buffer))
          (set-window-parameter window 'tab-line-cache nil)
          (force-mode-line-update t))
      (when (window-live-p window)
        (set-window-dedicated-p window dedicated)))))

(use-package
 bufler
 :ensure nil
 :demand t
 :custom
 ;; Keep the narrow layout while adding a coloured file-type icon.
 (bufler-columns '("Icon" "Name"))
 (bufler-list-switch-buffer-action
  '((display-buffer-use-some-window display-buffer-pop-up-window)
    (inhibit-same-window . t)))
 :hook (bufler-list-mode . evil-local-mode)
 :config
 ;; Tabspaces already limits this list to one project, so group directly by
 ;; major mode rather than adding Bufler's redundant project level.
 (setq bufler-groups (list (bufler-group 'auto-mode)))
 (jls/bufler-register-columns)
 (set-face-attribute 'bufler-buffer nil :inherit 'treemacs-file-face)
 (set-face-attribute 'bufler-buffer-special nil
                     :inherit 'font-lock-comment-face
                     :slant 'italic)
 (evil-collection-init 'bufler)
 (keymap-set bufler-list-mode-map "q" #'ignore)
 (add-to-list
  'display-buffer-alist
  '("\\`\\*Bufler:.*\\*\\'" (jls/display-project-bufler-in-sidebar)))
 (advice-remove
  #'switch-to-buffer #'jls/switch-to-project-bufler-in-sidebar)
 (advice-add
  #'switch-to-buffer
  :around #'jls/switch-to-project-bufler-in-sidebar)
 ;; Retain Evil Collection's standard Bufler keys while routing commands which
 ;; refresh the list through the project-scoped wrappers.
 (evil-collection-define-key
  'normal
  'bufler-list-mode-map
  "B"
  #'jls/bufler-refresh-project
  "D"
  #'jls/bufler-kill-project-buffers
  "P"
  #'jls/bufler-preview-mode
  "w"
  #'jls/bufler-save-project-buffers
  "q"
  #'ignore
  "z"
  #'magit-section-toggle)
 (add-hook
  'buffer-list-update-hook #'jls/bufler-schedule-auto-refresh)
 (add-hook
  'window-buffer-change-functions
  #'jls/bufler-preview-cleanup-unselected)
 (add-hook
  'window-selection-change-functions
  #'jls/bufler-preview-cleanup-unselected))

(provide 'jls-bufler)
;;; jls-bufler.el ends here
