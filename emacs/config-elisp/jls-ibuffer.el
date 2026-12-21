;;; jls-ibuffer.el --- Project Ibuffer sidebar -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep a project-scoped Ibuffer list beside Treemacs in each Tabspaces
;; workspace.  Group buffers by major mode, preserve the shared side window,
;; preview buffers in an ordinary window and show live Agent Shell activity.

;;; Code:

(require 'cl-lib)
(require 'ibuf-ext)
(require 'ibuf-macs)
(require 'ibuffer)
(require 'jls-projects)
(require 'map)
(require 'nerd-icons)
(require 'seq)

(declare-function agent-shell-subscribe-to "agent-shell"
                  (&key shell-buffer event on-event))
(declare-function evil-collection-define-key "evil-collection"
                  (states keymaps &rest bindings))
(declare-function evil-collection-init "evil-collection"
                  (&optional modes))
(declare-function tab-line-select-tab-buffer "tab-line"
                  (buffer &optional window))
(declare-function tab-line-tab-name-buffer "tab-line"
                  (buffer &optional buffers))
(declare-function tabspaces--current-tab-name "tabspaces")
(declare-function tabspaces--local-buffer-p "tabspaces" (buffer))

(defvar agent-shell--state)
(defvar ibuffer-filter-groups)
(defvar ibuffer-filtering-qualifiers)
(defvar ibuffer-hidden-filter-groups)
(defvar ibuffer-sorting-mode)
(defvar ibuffer-use-header-line)

(defvar-local jls/ibuffer-project-list-p nil
  "Whether this Ibuffer list is scoped to its Tabspaces project.")

(defvar-local jls/ibuffer-project-buffer-snapshot nil
  "Project-local buffers present at the last Ibuffer refresh.")

(defvar jls/ibuffer-auto-refresh-timer nil
  "Idle timer waiting to refresh the current project's Ibuffer list.")

(defvar jls/ibuffer-auto-refreshing-p nil
  "Whether an automatic project Ibuffer refresh is in progress.")

(defvar jls/ibuffer-agent-status-timer nil
  "Timer animating Agent Shell status cells in project Ibuffer lists.")

(defvar jls/ibuffer-agent-spinner-index 0
  "Current frame index for project Ibuffer Agent Shell spinners.")

(defconst jls/ibuffer-agent-spinner-height 1.0
  "Height of Agent Shell spinner glyphs relative to surrounding text.")

(defconst jls/ibuffer-agent-spinner-frames
  '("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
  "Braille ring frames displayed while Agent Shell is busy.")

(defvar-local jls/ibuffer-agent-event-subscription nil
  "Agent Shell event subscription which starts sidebar animation.")

(defvar jls/ibuffer-preview-mode)

(defvar-local jls/ibuffer-preview-window-state nil
  "Saved window state replaced by the current temporary preview.")

(defvar-local jls/ibuffer-preview-target nil
  "Buffer row most recently handled by Ibuffer preview mode.")

(define-ibuffer-column
 jls-status (:name " ")
 (let ((display (jls/ibuffer-agent-status-frame buffer)))
   (when display
     (jls/ibuffer-ensure-agent-status-timer))
   (propertize " "
               'jls-ibuffer-agent-buffer
               buffer
               'display
               display)))

(define-ibuffer-column
 jls-icon
 (:name " ")
 (or (nerd-icons-icon-for-buffer :height 0.9 :v-adjust -0.05) ""))

(define-ibuffer-column
 jls-name (:name "Name")
 (let* ((mode-annotation
         (when (memq major-mode '(dired-mode magit-status-mode))
           (propertize (concat
                        (string-remove-suffix
                         "-mode" (symbol-name major-mode))
                        " ")
                       'face 'font-lock-type-face)))
        (name
         (propertize (buffer-name)
                     'face
                     (if buffer-file-name
                         'treemacs-file-face
                       '(:inherit
                         font-lock-comment-face
                         :slant italic))))
        (modified
         (when (and buffer-file-name (buffer-modified-p))
           (propertize "*" 'face 'font-lock-warning-face))))
   (concat mode-annotation name modified)))

(defun jls/ibuffer-buffer-at-point ()
  "Return the live Ibuffer buffer represented by the row at point."
  (ibuffer-current-buffer))

(defun jls/ibuffer-mouse-select (event)
  "Select the Ibuffer row clicked in mouse EVENT."
  (interactive "e")
  (let* ((position (event-start event))
         (window (posn-window position))
         (point (posn-point position)))
    (when (and (windowp window) (integer-or-marker-p point))
      (select-window window)
      (goto-char point))))

(defun jls/ibuffer-mouse-activate (event)
  "Activate the filter group or buffer row clicked in mouse EVENT."
  (interactive "e")
  (jls/ibuffer-mouse-select event)
  (if (or (get-text-property (point) 'ibuffer-filter-group-name)
          (get-text-property
           (line-beginning-position) 'ibuffer-filter-group))
      (jls/ibuffer-toggle-filter-group)
    (when (jls/ibuffer-buffer-at-point)
      (jls/ibuffer-visit-project-buffer))))

(defun jls/ibuffer-find-preview-window ()
  "Return a suitable ordinary window for a temporary Ibuffer preview."
  (seq-find
   (lambda (window)
     (and (not (eq window (selected-window)))
          (not (window-parameter window 'window-side))
          (not (window-dedicated-p window))))
   (window-list nil 'no-minibuffer)))

(defun jls/ibuffer-save-preview-window-state (window)
  "Save WINDOW's state before displaying a temporary Ibuffer preview."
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

(defun jls/ibuffer-restore-preview-window ()
  "Restore the window replaced by the current temporary preview."
  (when-let* ((state jls/ibuffer-preview-window-state)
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
   jls/ibuffer-preview-window-state nil
   jls/ibuffer-preview-target nil)
  (force-mode-line-update t))

(defun jls/ibuffer-preview-update ()
  "Update the temporary preview to match the Ibuffer row at point."
  (when jls/ibuffer-preview-mode
    (let ((target (jls/ibuffer-buffer-at-point)))
      (unless (eq target jls/ibuffer-preview-target)
        (jls/ibuffer-restore-preview-window)
        (setq jls/ibuffer-preview-target target)
        (when (and target (not (get-buffer-window target)))
          (if-let ((window (jls/ibuffer-find-preview-window)))
              (let ((dedicated (window-dedicated-p window)))
                (setq jls/ibuffer-preview-window-state
                      (jls/ibuffer-save-preview-window-state window))
                (set-window-dedicated-p window nil)
                (set-window-buffer window target)
                (set-window-dedicated-p window dedicated))
            (setq jls/ibuffer-preview-target nil)
            (message
             "There is no ordinary window available for preview")))))))

(defun jls/ibuffer-preview-finish (&optional keep-preview)
  "Disable Ibuffer preview mode, restoring unless KEEP-PREVIEW is non-nil."
  (when jls/ibuffer-preview-mode
    (when keep-preview
      (setq
       jls/ibuffer-preview-window-state nil
       jls/ibuffer-preview-target nil))
    (jls/ibuffer-preview-mode -1)))

(defun jls/ibuffer-preview-cleanup-unselected (&rest _arguments)
  "Finish previews belonging to Ibuffer buffers no longer selected or shown."
  (dolist (buffer (buffer-list))
    (when (buffer-local-value 'jls/ibuffer-preview-mode buffer)
      (with-current-buffer buffer
        (unless (eq (window-buffer (selected-window)) buffer)
          (let* ((state jls/ibuffer-preview-window-state)
                 (preview-window
                  (and state (plist-get state :window)))
                 (keep-preview
                  (and (window-live-p preview-window)
                       (eq (selected-window) preview-window)
                       (eq
                        (window-buffer preview-window)
                        jls/ibuffer-preview-target))))
            (jls/ibuffer-preview-finish keep-preview)))))))

(defun jls/ibuffer-preview-kill-buffer ()
  "Restore a temporary preview before killing its Ibuffer buffer."
  (jls/ibuffer-preview-mode -1))

(define-minor-mode jls/ibuffer-preview-mode
  "Follow point in Ibuffer with a temporary preview in an ordinary window."
  :init-value nil
  :lighter
  nil
  (if jls/ibuffer-preview-mode
      (progn
        (add-hook 'post-command-hook #'jls/ibuffer-preview-update
                  nil
                  t)
        (add-hook 'kill-buffer-hook #'jls/ibuffer-preview-kill-buffer
                  nil
                  t)
        (jls/ibuffer-preview-update))
    (remove-hook 'post-command-hook #'jls/ibuffer-preview-update t)
    (remove-hook 'kill-buffer-hook #'jls/ibuffer-preview-kill-buffer
                 t)
    (jls/ibuffer-restore-preview-window)))

(defun jls/ibuffer-project-buffer-name ()
  "Return the Ibuffer buffer name for the current project workspace."
  (format "*Ibuffer:%s*" (tabspaces--current-tab-name)))

(defun jls/ibuffer-current-project-buffers ()
  "Return the live buffers belonging to the current Tabspaces project."
  (seq-filter #'tabspaces--local-buffer-p (buffer-list)))

(defun jls/ibuffer-mode-filter-groups ()
  "Return major-mode filter groups for the current Tabspaces project."
  (mapcar
   (lambda (mode)
     (cons
      (string-remove-suffix "-mode" (symbol-name mode))
      `((mode . ,mode))))
   (sort (seq-uniq
          (mapcar
           (lambda (buffer) (buffer-local-value 'major-mode buffer))
           (seq-remove
            (lambda (buffer)
              (eq
               (buffer-local-value 'major-mode buffer) 'ibuffer-mode))
            (jls/ibuffer-current-project-buffers))))
         (lambda (left right)
           (string-lessp (symbol-name left) (symbol-name right))))))

(defun jls/ibuffer-buffer-sets-equal-p (left right)
  "Return non-nil when buffer lists LEFT and RIGHT contain the same buffers."
  (and (= (length left) (length right))
       (cl-every (lambda (buffer) (memq buffer right)) left)))

(defun jls/ibuffer-record-project-buffer-snapshot ()
  "Record the current project's buffer set in the current Ibuffer buffer."
  (setq-local jls/ibuffer-project-buffer-snapshot
              (jls/ibuffer-current-project-buffers)))

(defun jls/ibuffer-current-project-list-buffer ()
  "Return the current project's Ibuffer list buffer, when it exists."
  (and (jls/current-project-root)
       (get-buffer (jls/ibuffer-project-buffer-name))))

(defun jls/project-sidebar-window ()
  "Return the current frame's project sidebar window, when it exists."
  (seq-find
   (lambda (window)
     (window-parameter window 'jls/project-sidebar-buffers))
   (window-list nil 'no-minibuffer)))

(defun jls/project-sidebar-window-for-buffer (buffer)
  "Return the current frame's project sidebar window assigned to BUFFER."
  (seq-find
   (lambda (window)
     (memq
      buffer (window-parameter window 'jls/project-sidebar-buffers)))
   (window-list nil 'no-minibuffer)))

(defun jls/display-project-ibuffer-in-sidebar (buffer _alist)
  "Display project Ibuffer BUFFER only in its assigned sidebar window."
  (if-let ((window (jls/project-sidebar-window-for-buffer buffer)))
      (let ((dedicated (window-dedicated-p window)))
        (unwind-protect
            (progn
              (set-window-dedicated-p window nil)
              (set-window-buffer window buffer)
              window)
          (when (window-live-p window)
            (set-window-dedicated-p window dedicated))))
    (user-error
     "This Ibuffer buffer belongs to an inactive project sidebar")))

(defun jls/switch-to-project-ibuffer-in-sidebar
    (function buffer-or-name &rest arguments)
  "Call FUNCTION for BUFFER-OR-NAME, keeping project Ibuffer in its sidebar."
  (let ((buffer (get-buffer buffer-or-name)))
    (if (and buffer
             (buffer-local-value 'jls/ibuffer-project-list-p buffer)
             (not
              (memq
               buffer
               (window-parameter nil 'jls/project-sidebar-buffers))))
        (if-let ((window
                  (jls/project-sidebar-window-for-buffer buffer)))
            (progn
              (select-window window)
              (tab-line-select-tab-buffer buffer window)
              buffer)
          (user-error
           "This Ibuffer buffer belongs to an inactive project sidebar"))
      (apply function buffer-or-name arguments))))

(defun jls/ibuffer-visit-project-buffer ()
  "Visit the buffer at point, using an ordinary window for project lists."
  (interactive)
  (let ((target (ibuffer-current-buffer t)))
    (if (not jls/ibuffer-project-list-p)
        (switch-to-buffer target)
      (jls/ibuffer-preview-finish
       (eq target jls/ibuffer-preview-target))
      (if-let ((window
                (display-buffer target
                                '((display-buffer-use-some-window
                                   display-buffer-pop-up-window)
                                  (inhibit-same-window . t)))))
          (select-window window)
        (user-error "Unable to display %s" (buffer-name target))))))

(defun jls/ibuffer-strip-title ()
  "Remove Ibuffer's column title from the narrow project sidebar."
  (when (get-text-property (point-min) 'ibuffer-title)
    (let ((inhibit-read-only t))
      (with-silent-modifications
        (delete-region
         (point-min)
         (or (next-single-property-change (point-min) 'ibuffer-title
                                          nil (point-max))
             (point-max)))))))

(defun jls/ibuffer-finish-project-update ()
  "Restore project-specific state after updating the current Ibuffer."
  (when jls/ibuffer-project-list-p
    (jls/ibuffer-strip-title)
    (jls/ibuffer-record-project-buffer-snapshot)))

(defun jls/ibuffer-update-project-state (function &rest arguments)
  "Call Ibuffer update FUNCTION with project grouping, then restore state."
  (if (not jls/ibuffer-project-list-p)
      (apply function arguments)
    (let ((jls/ibuffer-auto-refreshing-p t))
      (setq-local ibuffer-filter-groups
                  (jls/ibuffer-mode-filter-groups))
      (prog1 (apply function arguments)
        (jls/ibuffer-finish-project-update)))))

(defun jls/ibuffer-refresh-current-project-list ()
  "Refresh the current project's Ibuffer list from any selected buffer."
  (when-let ((buffer (jls/ibuffer-current-project-list-buffer)))
    (with-current-buffer buffer
      (when jls/ibuffer-preview-mode
        (jls/ibuffer-preview-mode -1))
      (ibuffer-update nil t))))

(defun jls/ibuffer-auto-refresh-current-project ()
  "Refresh the current project's Ibuffer list."
  (setq jls/ibuffer-auto-refresh-timer nil)
  (let ((jls/ibuffer-auto-refreshing-p t)
        (inhibit-message t))
    (jls/ibuffer-refresh-current-project-list)))

(defun jls/ibuffer-schedule-auto-refresh ()
  "Schedule Ibuffer when the current project's buffer membership changes."
  (unless jls/ibuffer-auto-refreshing-p
    (when-let ((buffer (jls/ibuffer-current-project-list-buffer)))
      (let ((current (jls/ibuffer-current-project-buffers))
            (previous
             (buffer-local-value
              'jls/ibuffer-project-buffer-snapshot buffer)))
        (unless (jls/ibuffer-buffer-sets-equal-p current previous)
          (when (timerp jls/ibuffer-auto-refresh-timer)
            (cancel-timer jls/ibuffer-auto-refresh-timer))
          (setq jls/ibuffer-auto-refresh-timer
                (run-with-idle-timer
                 0.1
                 nil
                 #'jls/ibuffer-auto-refresh-current-project)))))))

(defun jls/ibuffer-refresh-project ()
  "Refresh the current project-scoped Ibuffer list."
  (interactive)
  (when jls/ibuffer-preview-mode
    (jls/ibuffer-preview-mode -1))
  (ibuffer-update nil t))

(defun jls/ibuffer-toggle-filter-group ()
  "Toggle the Ibuffer filter group containing point."
  (interactive)
  (let ((group
         (or (get-text-property (point) 'ibuffer-filter-group-name)
             (get-text-property
              (line-beginning-position) 'ibuffer-filter-group))))
    (unless group
      (user-error "No filter group at point"))
    (if-let ((heading
              (text-property-any
               (point-min)
               (point-max)
               'ibuffer-filter-group-name
               group)))
        (progn
          (goto-char heading)
          (ibuffer-toggle-filter-group))
      (user-error "No heading for filter group %s" group))))

(defun jls/project-sidebar-tabs ()
  "Return the live buffers assigned to the selected project sidebar."
  (seq-filter
   #'buffer-live-p
   (window-parameter nil 'jls/project-sidebar-buffers)))

(defun jls/project-sidebar-tab-name (buffer buffers)
  "Return a short tab name for project sidebar BUFFER among BUFFERS."
  (pcase (buffer-local-value 'major-mode buffer)
    ('treemacs-mode "Treemacs")
    ('ibuffer-mode "Ibuffer")
    ('forge-topics-mode "Issues")
    (_ (tab-line-tab-name-buffer buffer buffers))))

(defun jls/project-sidebar-forge-buffer (workspace)
  "Return the live Forge sidebar buffer belonging to WORKSPACE."
  (when-let ((root (car (rassoc workspace tabspaces-project-tab-map))))
    (setq root (file-truename (expand-file-name root)))
    (seq-find
     (lambda (buffer)
       (with-current-buffer buffer
         (and (bound-and-true-p jls/forge-sidebar-mode)
              (equal (file-truename default-directory) root))))
     (buffer-list))))

(defun jls/repair-project-sidebar (&optional frame workspace)
  "Restore project sidebar tabs for WORKSPACE on FRAME."
  (let* ((frame (or frame (selected-frame)))
         (workspace
          (or workspace
              (with-selected-frame frame
                (tabspaces--current-tab-name))))
         (treemacs-buffer
          (get-buffer (format " *Treemacs-Buffer-Tab %s" workspace)))
         (ibuffer-buffer
          (get-buffer (format "*Ibuffer:%s*" workspace)))
         (window
          (and treemacs-buffer
               (get-buffer-window treemacs-buffer frame))))
    (when (and (window-live-p window) (buffer-live-p ibuffer-buffer))
      (let* ((existing
              (seq-filter
               #'buffer-live-p
               (append
                (window-parameter window 'jls/project-sidebar-buffers)
                (window-parameter window 'tab-line-buffers))))
             (required
              (delq
               nil
               (list
                treemacs-buffer
                ibuffer-buffer
                (jls/project-sidebar-forge-buffer workspace))))
             (buffers
              (append
               required
               (seq-remove
                (lambda (buffer) (memq buffer required)) existing))))
        (unless (jls/ibuffer-buffer-sets-equal-p
                 buffers
                 (window-parameter
                  window 'jls/project-sidebar-buffers))
          (set-window-parameter
           window 'jls/project-sidebar-buffers buffers)
          (set-window-parameter window 'tab-line-buffers buffers)
          (set-window-parameter window 'tab-line-cache nil))
        (dolist (buffer required)
          (with-current-buffer buffer
            (jls/configure-project-sidebar-buffer)))
        (when (fboundp 'jls/set-window-tab-line-visibility)
          (jls/set-window-tab-line-visibility window))
        (force-mode-line-update t)))))

(defun jls/repair-selected-project-sidebar (_old-tab new-tab)
  "Restore sidebar tabs after selecting NEW-TAB from OLD-TAB."
  (run-with-idle-timer 0 nil #'jls/repair-project-sidebar
                       (selected-frame)
                       (alist-get 'name new-tab)))

(defun jls/configure-project-sidebar-buffer ()
  "Configure the current buffer to retain the project sidebar tab line."
  (when (derived-mode-p 'ibuffer-mode)
    (setq-local header-line-format nil))
  (setq-local tab-line-tab-name-function
              #'jls/project-sidebar-tab-name)
  (setq-local tab-line-tabs-function #'jls/project-sidebar-tabs)
  (tab-line-mode 1))

(defun jls/open-project-ibuffer-tab ()
  "Add a project-scoped Ibuffer tab to the selected Treemacs window."
  (let* ((window (selected-window))
         (treemacs-buffer (current-buffer))
         (dedicated (window-dedicated-p window))
         (name (jls/ibuffer-project-buffer-name))
         (ibuffer-buffer (get-buffer-create name)))
    (set-window-dedicated-p window nil)
    (unwind-protect
        (progn
          (ibuffer
           nil name
           '((predicate
              .
              (tabspaces--local-buffer-p (current-buffer))))
           nil nil (jls/ibuffer-mode-filter-groups)
           '((jls-status
              " " jls-icon " " (jls-name 18 -1 :left :elide))))
          (with-current-buffer ibuffer-buffer
            (setq-local
             jls/ibuffer-project-list-p t
             ibuffer-display-summary nil
             ibuffer-filtering-qualifiers
             '((predicate
                .
                (tabspaces--local-buffer-p (current-buffer))))
             ibuffer-show-empty-filter-groups nil
             ibuffer-sorting-mode 'alphabetic
             ibuffer-use-header-line nil)
            (jls/configure-project-sidebar-buffer)
            ;; Apply settings which were established after `ibuffer' performed
            ;; its initial render.
            (ibuffer-update nil t))
          (with-current-buffer treemacs-buffer
            (jls/configure-project-sidebar-buffer))
          (set-window-buffer window treemacs-buffer)
          (set-window-parameter
           window
           'jls/project-sidebar-buffers
           (list treemacs-buffer ibuffer-buffer))
          (set-window-parameter
           window
           'tab-line-buffers
           (list treemacs-buffer ibuffer-buffer))
          (set-window-parameter window 'tab-line-cache nil)
          (force-mode-line-update t))
      (when (window-live-p window)
        (set-window-dedicated-p window dedicated)))))

(defun jls/ibuffer-agent-busy-p (buffer)
  "Return non-nil when Agent Shell BUFFER has an active heartbeat."
  (and (buffer-live-p buffer)
       (with-current-buffer buffer
         (and (derived-mode-p 'agent-shell-mode)
              (boundp 'agent-shell--state) agent-shell--state
              (memq
               (map-nested-elt
                agent-shell--state '(:heartbeat :status))
               '(started busy))))))

(defun jls/ibuffer-agent-status-frame (buffer)
  "Return Agent Shell BUFFER's current spinner frame, or nil when idle."
  (when (jls/ibuffer-agent-busy-p buffer)
    (propertize (nth
                 jls/ibuffer-agent-spinner-index
                 jls/ibuffer-agent-spinner-frames)
                'face
                `(:inherit
                  warning
                  :height ,jls/ibuffer-agent-spinner-height))))

(defun jls/ibuffer-update-agent-statuses ()
  "Update Agent Shell status cells and stop their timer once all are idle."
  (let ((busy nil))
    (dolist (buffer (buffer-list))
      (when (jls/ibuffer-agent-busy-p buffer)
        (setq busy t)))
    (when busy
      (setq jls/ibuffer-agent-spinner-index
            (mod
             (1+ jls/ibuffer-agent-spinner-index)
             (length jls/ibuffer-agent-spinner-frames))))
    (dolist (ibuffer-buffer (buffer-list))
      (when (buffer-local-value
             'jls/ibuffer-project-list-p ibuffer-buffer)
        (with-current-buffer ibuffer-buffer
          (let ((inhibit-read-only t)
                (position (point-min)))
            (with-silent-modifications
              (while (< position (point-max))
                (let* ((agent
                        (get-text-property
                         position 'jls-ibuffer-agent-buffer))
                       (next
                        (next-single-property-change
                         position 'jls-ibuffer-agent-buffer
                         nil (point-max))))
                  (when agent
                    (put-text-property
                     position
                     next
                     'display
                     (jls/ibuffer-agent-status-frame agent)))
                  (setq position next)))))
          (force-window-update ibuffer-buffer))))
    (unless busy
      (when (timerp jls/ibuffer-agent-status-timer)
        (cancel-timer jls/ibuffer-agent-status-timer))
      (setq jls/ibuffer-agent-status-timer nil))))

(defun jls/ibuffer-ensure-agent-status-timer ()
  "Start the shared Agent Shell status timer when necessary."
  (when (and (seq-some #'jls/ibuffer-agent-busy-p (buffer-list))
             (not (timerp jls/ibuffer-agent-status-timer)))
    (setq jls/ibuffer-agent-spinner-index 0)
    (setq jls/ibuffer-agent-status-timer
          (run-at-time 0 0.12 #'jls/ibuffer-update-agent-statuses))))

(defun jls/ibuffer-handle-agent-event (event)
  "Start status animation for a relevant Agent Shell EVENT."
  (pcase (map-elt event :event)
    ('init-started
     ;; Agent Shell starts its heartbeat immediately after emitting this
     ;; event, so defer the check until the current event stack has unwound.
     (run-at-time 0 nil #'jls/ibuffer-ensure-agent-status-timer))
    ('input-submitted (jls/ibuffer-ensure-agent-status-timer))))

(defun jls/ibuffer-subscribe-to-agent-events ()
  "Subscribe the current Agent Shell buffer to sidebar status events."
  (unless jls/ibuffer-agent-event-subscription
    (setq-local jls/ibuffer-agent-event-subscription
                (agent-shell-subscribe-to
                 :shell-buffer (current-buffer)
                 :on-event #'jls/ibuffer-handle-agent-event))))

(use-package
 ibuffer
 :ensure nil
 :demand t
 :hook (ibuffer-mode . evil-local-mode)
 :config (setq ibuffer-expert t) (evil-collection-init 'ibuffer)
 (keymap-set
  ibuffer-mode-map "RET" #'jls/ibuffer-visit-project-buffer)
 (keymap-set
  ibuffer-mode-map "<down-mouse-1>" #'jls/ibuffer-mouse-select)
 (keymap-set
  ibuffer-mode-map "<double-mouse-1>" #'jls/ibuffer-mouse-activate)
 (keymap-set ibuffer-mode-map "q" #'ignore)
 (evil-collection-define-key
  'normal
  'ibuffer-mode-map
  (kbd "RET")
  #'jls/ibuffer-visit-project-buffer
  "B"
  #'jls/ibuffer-refresh-project
  "D"
  #'ibuffer-do-delete
  "P"
  #'jls/ibuffer-preview-mode
  "w"
  #'ibuffer-do-save
  "q"
  #'ignore
  "z"
  #'jls/ibuffer-toggle-filter-group)
 ;; Evil's state maps take precedence over the ordinary major-mode map for
 ;; mouse events, so bind these explicitly in Ibuffer's normal state too.
 (evil-define-key
  'normal
  ibuffer-mode-map
  [down-mouse-1]
  #'jls/ibuffer-mouse-select
  [double-mouse-1]
  #'jls/ibuffer-mouse-activate)
 (add-to-list
  'display-buffer-alist
  '("\\`\\*Ibuffer:.*\\*\\'"
    (jls/display-project-ibuffer-in-sidebar)))
 (add-to-list
  'window-persistent-parameters '(jls/project-sidebar-buffers . writable))
 (advice-remove
  #'switch-to-buffer #'jls/switch-to-project-ibuffer-in-sidebar)
 (advice-add
  #'switch-to-buffer
  :around #'jls/switch-to-project-ibuffer-in-sidebar)
 (advice-remove #'ibuffer-update #'jls/ibuffer-update-project-state)
 (advice-add
  #'ibuffer-update
  :around #'jls/ibuffer-update-project-state)
 (add-hook
  'buffer-list-update-hook #'jls/ibuffer-schedule-auto-refresh)
 (add-hook
  'window-buffer-change-functions
  #'jls/ibuffer-preview-cleanup-unselected)
 (add-hook
  'window-selection-change-functions
  #'jls/ibuffer-preview-cleanup-unselected)
 (add-hook
  'tab-bar-tab-post-select-functions
  #'jls/repair-selected-project-sidebar)
 (dolist (frame (frame-list))
   (jls/repair-project-sidebar frame)))

(with-eval-after-load 'agent-shell
  (add-hook
   'agent-shell-mode-hook #'jls/ibuffer-subscribe-to-agent-events)
  ;; Also cover Agent Shell buffers which predate loading or reloading this
  ;; module, rather than waiting for their major-mode hook to run again.
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (derived-mode-p 'agent-shell-mode)
        (jls/ibuffer-subscribe-to-agent-events))))
  (jls/ibuffer-ensure-agent-status-timer))

(provide 'jls-ibuffer)
;;; jls-ibuffer.el ends here
