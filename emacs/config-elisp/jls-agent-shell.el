;;; jls-agent-shell.el --- Agent Shell task configuration -*- lexical-binding: t; -*-

;;; Commentary:
;; Agent Shell configuration shared by full editor sessions and the dedicated
;; terminal profile.

;;; Code:

(declare-function agent-shell-insert "agent-shell" (&rest arguments))
(declare-function agent-shell-set-session-model "agent-shell"
                  (&optional on-success))
(declare-function agent-shell-submit "agent-shell" (&optional arg))
(declare-function shell-maker-set-buffer-name "shell-maker"
                  (buffer new-name))

(defface jls/agent-shell-user-input
  '((((class color) (background dark))
     (:inherit
      agent-shell-markdown-source-block
      :background "#1f3b5b"
      :foreground "#d7e9ff"
      :extend t))
    (((class color) (background light))
     (:inherit
      agent-shell-markdown-source-block
      :background "#dbeafe"
      :foreground "#1e3a5f"
      :extend t))
    (t
     (:inherit
      agent-shell-markdown-source-block
      :inverse-video t
      :extend t)))
  "Blue panel face for submitted Agent Shell prompts."
  :group 'agent-shell)

(defvar-local jls/agent-shell-active-input-borders nil
  "Overlays drawing the borders of the active Agent Shell input.")

(defvar-local jls/agent-shell-input-borders-enabled nil
  "Non-nil once an Agent Shell buffer is ready for input borders.")

(defvar-local jls/agent-shell-resuming-session nil
  "Non-nil when the Agent Shell buffer is restoring an existing session.")

(defun jls/agent-shell-set-session-title (buffer title)
  "Set the persistent Pi session TITLE associated with BUFFER.

Interactively, use the current Agent Shell buffer and prompt for the title."
  (interactive (list
                (current-buffer) (read-string "Session title: ")))
  (unless (buffer-live-p buffer)
    (user-error "The Agent Shell buffer no longer exists"))
  (let ((title (string-trim title)))
    (when (string-empty-p title)
      (user-error "Session title cannot be empty"))
    (when (string-match-p "[\r\n]" title)
      (user-error "Session title must be a single line"))
    (with-current-buffer buffer
      (unless (derived-mode-p 'agent-shell-mode)
        (user-error "Not in an Agent Shell buffer")))
    (agent-shell-insert
     :text (concat "/name " title)
     :submit t
     :no-focus t
     :shell-buffer buffer)))

(defun jls/agent-shell-rename-buffer (name _unique)
  "Rename the current Agent Shell buffer to NAME through Shell Maker."
  (shell-maker-set-buffer-name (current-buffer) name))

(defun jls/agent-shell-update-session-title-after-rename ()
  "Persist the current buffer name as the Pi session title."
  (jls/agent-shell-set-session-title (current-buffer) (buffer-name)))

(defun jls/agent-shell-cwd ()
  "Return the active workspace's project root with standard fallbacks."
  (or (when (fboundp 'jls/current-project-root)
        (jls/current-project-root))
      (when-let ((project (project-current)))
        (project-root project))
      default-directory))

(defun jls/agent-shell-input-rule ()
  "Return a window-width horizontal rule for an Agent Shell prompt."
  (let* ((window
          (or (get-buffer-window (current-buffer) t)
              (selected-window)))
         ;; Avoid wrapping at the terminal's final column.
         (width (max 1 (1- (window-body-width window)))))
    (propertize (make-string width ?─) 'face 'shadow)))

(defun jls/agent-shell-refresh-input-borders ()
  "Resize the prompt border overlays in the current Agent Shell buffer."
  (when (derived-mode-p 'agent-shell-mode)
    (let ((rule (jls/agent-shell-input-rule)))
      (dolist (overlay (overlays-in (point-min) (point-max)))
        (pcase (overlay-get overlay 'jls-agent-shell-input-border)
          ('top
           (overlay-put overlay 'before-string (concat rule "\n")))
          ('bottom
           ;; Anchor the caret beside the real input rather than after the
           ;; lower rule in this single active-prompt overlay.
           (overlay-put
            overlay 'after-string
            (concat (propertize " " 'cursor t) "\n" rule))))))))

(defun jls/agent-shell-add-input-borders (&rest _ignored)
  "Add borders around the newest Agent Shell input area.

_IGNORED accepts the arguments supplied by shell-maker's output filter."
  (when (and jls/agent-shell-input-borders-enabled
             (derived-mode-p 'agent-shell-mode)
             (bound-and-true-p comint-prompt-regexp))
    (save-excursion
      ;; Agent Shell renders output narrowed to above the live prompt (see
      ;; `agent-shell--with-buffer-narrowed-to'); work on the full buffer.
      (save-restriction
        (widen)
        (goto-char (point-max))
        (when (re-search-backward comint-prompt-regexp nil t)
          (let* ((prompt-start (match-beginning 0))
                 (prompt-end (match-end 0))
                 (process (get-buffer-process (current-buffer)))
                 (input-start
                  (and process
                       (marker-position (process-mark process))))
                 (existing
                  (seq-some
                   (lambda (overlay)
                     (eq
                      (overlay-get
                       overlay 'jls-agent-shell-input-border)
                      'top))
                   (overlays-in
                    prompt-start (min (point-max) (1+ prompt-end))))))
            ;; During response rendering, the newest textual prompt is still the
            ;; submitted one.  Only decorate a prompt when the process mark says
            ;; that it is the active input prompt.
            (when (and input-start
                       (= prompt-end input-start)
                       (not existing))
              ;; Exclude text inserted at the prompt's front.  Persistent-prompt
              ;; session replay and streaming output are inserted immediately
              ;; before the live prompt; a non-advancing overlay would grow over
              ;; that output and its `display' property would hide the history.
              (let ((top
                     (make-overlay prompt-start prompt-end nil t nil))
                    (bottom (make-overlay (point-max) (point-max))))
                (overlay-put top 'jls-agent-shell-input-border 'top)
                (overlay-put top 'display "")
                (overlay-put
                 bottom 'jls-agent-shell-input-border 'bottom)
                (setq-local jls/agent-shell-active-input-borders
                            (cons top bottom))
                (jls/agent-shell-refresh-input-borders)))))))))

(defun jls/agent-shell-follow-active-input (&rest _ignored)
  "Keep the lower input border below text as it is entered."
  (when-let ((bottom (cdr jls/agent-shell-active-input-borders)))
    (when (overlayp bottom)
      ;; Streamed output is inserted with the buffer narrowed above the live
      ;; prompt (see `agent-shell--with-buffer-narrowed-to'), where
      ;; `point-max' is the prompt start.  Widen so the border tracks the
      ;; true end of input instead of being parked above the prompt.
      (save-restriction
        (widen)
        (move-overlay bottom (point-max) (point-max))))))


(defun jls/agent-shell-user-input-face-p (face)
  "Return non-nil when FACE identifies submitted Agent Shell input."
  (let ((faces
         (if (listp face)
             face
           (list face))))
    (or
     (memq 'comint-highlight-input faces)
     ;; Newer Agent Shell versions style submitted input with their own
     ;; face, which inherits `comint-highlight-input'.  Match it directly
     ;; so the input panels work with chat-mode labels disabled.
     (memq 'agent-shell-input faces))))

(defun jls/agent-shell-user-input-padding (count)
  "Return COUNT real newlines styled as user-input panel padding."
  (let ((prefix (propertize " " 'face 'jls/agent-shell-user-input)))
    (propertize (make-string count ?\n)
                'face
                'jls/agent-shell-user-input
                'font-lock-face
                'jls/agent-shell-user-input
                'line-prefix
                prefix
                'wrap-prefix
                prefix
                'jls-agent-shell-user-input-padding
                t
                'agent-shell-non-trimmable
                t
                'field
                'output
                'read-only
                t
                'front-sticky
                '(read-only)
                'rear-nonsticky
                '(face
                  font-lock-face
                  line-prefix
                  wrap-prefix
                  jls-agent-shell-user-input-padding
                  agent-shell-non-trimmable
                  field
                  read-only))))

(defun jls/agent-shell-style-user-inputs (start end &rest _ignored)
  "Render submitted user inputs from START to END as real-text panels."
  (when (derived-mode-p 'agent-shell-mode)
    (let ((position start)
          ranges)
      ;; Collect first so inserting padding cannot disturb the scan.  Pushing
      ;; produces reverse buffer order, which is also the safe insertion order.
      (while (< position end)
        (let* ((face (get-text-property position 'font-lock-face))
               (next
                (next-single-property-change position 'font-lock-face
                                             nil end)))
          (when (jls/agent-shell-user-input-face-p face)
            (push (cons position next) ranges))
          (setq position next)))
      (dolist (range ranges)
        (pcase-let ((`(,input-start . ,input-end) range))
          (let ((prefix
                 (propertize " " 'face 'jls/agent-shell-user-input)))
            (with-silent-modifications
              (let ((inhibit-read-only t))
                (add-text-properties
                 input-start input-end
                 `(face
                   jls/agent-shell-user-input
                   font-lock-face
                   jls/agent-shell-user-input
                   line-prefix
                   ,prefix
                   wrap-prefix
                   ,prefix))
                ;; Preserve this range's original end while later prompts are
                ;; padded first.  Without a marker, that insertion shifts END
                ;; and makes the current range absorb another prompt's padding
                ;; on every restyling pass.
                (let
                    ((end-marker
                      ;; Stay before existing padding that starts here.
                      (copy-marker input-end t)))
                  (unless (get-text-property
                           end-marker
                           'jls-agent-shell-user-input-padding)
                    ;; Replayed ACP prompts omit Comint's final newline.  Add
                    ;; one to terminate the text plus one blank padding line.
                    ;; Live Comint input needs only the latter.
                    (goto-char end-marker)
                    (insert
                     (jls/agent-shell-user-input-padding
                      (if (eq (char-before end-marker) ?\n)
                          1
                        2))))
                  (unless (and (> input-start (point-min))
                               (get-text-property
                                (1- input-start)
                                'jls-agent-shell-user-input-padding))
                    (goto-char input-start)
                    (insert (jls/agent-shell-user-input-padding 1)))
                  (set-marker end-marker nil))))))))))

(defun jls/agent-shell-style-last-submitted-input (&rest _ignored)
  "Style the input most recently submitted through Comint."
  (when (and (boundp 'comint-last-input-start)
             (boundp 'comint-last-input-end)
             comint-last-input-start
             comint-last-input-end)
    (let ((following-output (eobp)))
      (save-excursion
        (jls/agent-shell-style-user-inputs
         comint-last-input-start comint-last-input-end))
      (when following-output
        (goto-char (point-max))))))

(defun jls/agent-shell-follow-current-window ()
  "Make the selected Agent Shell window follow streaming output."
  (when (eq (window-buffer (selected-window)) (current-buffer))
    (set-window-parameter
     (selected-window) 'jls-agent-shell-following-output t)))

(defun jls/agent-shell-finish-active-input (&rest _ignored)
  "Remove input borders before the current prompt is submitted."
  (jls/agent-shell-follow-current-window)
  (pcase-let ((`(,top . ,bottom)
               jls/agent-shell-active-input-borders))
    (when (overlayp top)
      (delete-overlay top))
    (when (overlayp bottom)
      (delete-overlay bottom)))
  (setq-local jls/agent-shell-active-input-borders nil))

(defun jls/agent-shell-configure-bordered-prompt (config)
  "Configure the textual prompt hidden by borders in Pi agent CONFIG."
  (map-put!
   config
   :shell-prompt
   (propertize "Pi> " 'display "" 'rear-nonsticky '(display)))
  config)

(defun jls/agent-shell-return-to-input-on-insert ()
  "Move from Agent Shell scrollback to its input when entering insert state."
  (when (derived-mode-p 'agent-shell-mode)
    (when-let ((process (get-buffer-process (current-buffer))))
      (when (< (point) (marker-position (process-mark process)))
        (goto-char (point-max)))
      (jls/agent-shell-follow-current-window))))

(defun jls/agent-shell-self-insert-command ()
  "Move to the active prompt before inserting typed text."
  (interactive)
  (jls/agent-shell-return-to-input-on-insert)
  (call-interactively #'self-insert-command))

(defun jls/agent-shell-go-to-ready-prompt (&rest _ignored)
  "Style history and move visible windows to the bottom prompt."
  (jls/agent-shell-style-user-inputs (point-min) (point-max))
  (jls/agent-shell-follow-active-input)
  (goto-char (point-max))
  (dolist (window (get-buffer-window-list (current-buffer) nil t))
    (with-selected-window window
      (goto-char (point-max))
      ;; Leave one line below the input for its lower border.
      (recenter -2)
      (set-window-parameter
       (selected-window) 'jls-agent-shell-following-output t))))

(defun jls/agent-shell-record-session-selection (event)
  "Record from EVENT whether Agent Shell is resuming a session."
  (setq-local jls/agent-shell-resuming-session
              (and (map-nested-elt event '(:data :session-id)) t)))

(defun jls/agent-shell-hide-options-when-resuming
    (display-options &rest args)
  "Call DISPLAY-OPTIONS with ARGS unless resuming an existing session."
  (unless jls/agent-shell-resuming-session
    (apply display-options args)))

(defun jls/agent-shell-hide-command-fragment
    (update-fragment &rest args)
  "Call UPDATE-FRAGMENT with ARGS unless it lists slash commands."
  (unless (equal
           (plist-get args :block-id) "available_commands_update")
    (apply update-fragment args)))

(defun jls/agent-shell-follow-streaming-output
    (update-fragment &rest args)
  "Keep windows following output after UPDATE-FRAGMENT changes it."
  (let* ((state (plist-get args :state))
         (buffer (and state (map-elt state :buffer)))
         (windows
          (and (buffer-live-p buffer)
               (seq-filter
                (lambda (window)
                  (window-parameter
                   window 'jls-agent-shell-following-output))
                (get-buffer-window-list buffer nil t)))))
    (prog1 (apply update-fragment args)
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (dolist (window windows)
            ;; Follow only while the window's point is already at the end of
            ;; input; scrolling up moves point away and opts out of
            ;; following until input is entered again.
            (when (and (window-live-p window)
                       (eq (window-buffer window) buffer)
                       (= (window-point window) (point-max)))
              (set-window-point window (point-max)))))))))

(defun jls/agent-shell-clamp-scroll-below-prompt ()
  "Remove empty space scrolled in below the Agent Shell prompt area.

Scroll-bar drags set the window start directly and can overshoot the
end of the buffer, leaving blank rows under the prompt.  When the end
of the buffer is visible well above the bottom of the window, and the
buffer is taller than the window, scroll back down so the prompt area
rests at the bottom.  Scrolling up into the history is unaffected:
once the end of the buffer is out of view, do nothing."
  (dolist (window (get-buffer-window-list (current-buffer) nil t))
    (let ((eob-visibility (pos-visible-in-window-p (point-max) window t)))
      (when (and (consp eob-visibility)
                 (not (pos-visible-in-window-p (point-min) window t))
                 ;; The Y returned by `pos-visible-in-window-p' is in
                 ;; pixels measured from the top of the window (header
                 ;; included); compare like with like and allow one row
                 ;; of slack below the lower border.
                 (< (nth 1 eob-visibility)
                    (- (+ (window-body-height window t)
                          (window-header-line-height window))
                       (* 2 (frame-char-height
                             (window-frame window))))))
        (with-selected-window window
          (save-excursion
            (goto-char (point-max))
            (recenter -2)))))))

(defun jls/agent-shell-local-command-exit ()
  "Close the current Agent Shell buffer and its ACP client."
  (let ((kill-buffer-query-functions
         (remq
          #'shell-maker-kill-buffer-query
          kill-buffer-query-functions)))
    (kill-current-buffer)))

(defun jls/agent-shell-clear-active-input ()
  "Delete the current Agent Shell input without submitting it."
  (when-let* ((process (get-buffer-process (current-buffer)))
              (input-start (marker-position (process-mark process))))
    (delete-region input-start (point-max))))

(defun jls/agent-shell-local-command-resume ()
  "Open Pi's Agent Shell session-selection menu."
  (jls/agent-shell-clear-active-input)
  (agent-shell-pi-start-agent))

(defun jls/agent-shell-local-command-model ()
  "Open the Agent Shell model-selection menu."
  (jls/agent-shell-clear-active-input)
  (call-interactively #'agent-shell-set-session-model))

(defun jls/agent-shell-handle-local-command (submit &optional arg)
  "Handle a local command or call Agent Shell SUBMIT with ARG."
  (let* ((process (get-buffer-process (current-buffer)))
         (input-start
          (and process (marker-position (process-mark process))))
         (input
          (and input-start
               (buffer-substring-no-properties
                input-start (point-max)))))
    (pcase (and input (string-trim input))
      ("/exit" (jls/agent-shell-local-command-exit))
      ("/model" (jls/agent-shell-local-command-model))
      ("/resume" (jls/agent-shell-local-command-resume))
      (_ (funcall submit arg)))))

(defun jls/agent-shell-inside-double-quoted-input-p ()
  "Return non-nil when point is inside double quotes in active input."
  (when-let* ((process (get-buffer-process (current-buffer)))
              (input-start (marker-position (process-mark process)))
              ((<= input-start (point))))
    (let ((position input-start)
          (escaped nil)
          (quoted nil))
      (while (< position (point))
        (pcase (char-after position)
          (?\\ (setq escaped (not escaped)))
          (?\"
           (if escaped
               (setq escaped nil)
             (setq quoted (not quoted))))
          (_ (setq escaped nil)))
        (setq position (1+ position)))
      quoted)))

(defun jls/agent-shell-ordinary-file-completion-at-point ()
  "Complete ordinary file paths only inside double-quoted input."
  (when (jls/agent-shell-inside-double-quoted-input-p)
    (comint-completion-at-point)))

(defun jls/agent-shell-slash-command-completion ()
  "Complete Pi and local commands at the start of the active input."
  (when-let* ((process (get-buffer-process (current-buffer)))
              (input-start (marker-position (process-mark process)))
              ((<= input-start (point)))
              (input
               (buffer-substring-no-properties input-start (point)))
              ((string-match-p "\\`/[^[:space:]]*\\'" input))
              (commands
               (map-elt (agent-shell--state) :available-commands)))
    (let ((candidates
           (append
            '(("/exit" . "Close this Agent Shell")
              ("/model" . "Set the session model")
              ("/resume" . "Open the session-selection menu"))
            (mapcar
             (lambda (command)
               (cons
                (concat "/" (map-elt command 'name))
                (map-elt command 'description)))
             commands))))
      (list
       input-start (point) (mapcar #'car candidates)
       :annotation-function
       (lambda (candidate)
         (when-let ((description (cdr (assoc candidate candidates))))
           (concat "  " description)))
       :exclusive 'no))))

(defun jls/agent-shell-corfu-active-p ()
  "Return non-nil when Corfu is completing the active input."
  (and (bound-and-true-p corfu-mode)
       (bound-and-true-p completion-in-region-mode)
       (boundp 'corfu--candidates)
       corfu--candidates))

(defun jls/agent-shell-submit-or-complete (&optional arg)
  "Accept an active Corfu candidate, otherwise submit with optional ARG."
  (interactive "P")
  (if (jls/agent-shell-corfu-active-p)
      (corfu-complete)
    (agent-shell-submit arg)))

(defun jls/agent-shell-reset-input-history (&rest _ignored)
  "Keep Comint input history local to the current Agent Shell buffer.

Shell Maker normally loads one history file shared by every Agent Shell
buffer.  Session restoration replays the current chat's prompts after this
function runs, so starting with an empty ring leaves only that chat's prompts
in its history."
  (when (derived-mode-p 'agent-shell-mode)
    (setq-local
     comint-input-ring (make-ring comint-input-ring-size)
     comint-input-ring-index nil
     comint-stored-incomplete-input nil)))

(defun jls/agent-shell-previous-completion-or-input ()
  "Select the previous Corfu candidate or previous shell input."
  (interactive)
  (if (jls/agent-shell-corfu-active-p)
      (corfu-previous)
    (comint-previous-input 1)))

(defun jls/agent-shell-next-completion-or-input ()
  "Select the next Corfu candidate or next shell input."
  (interactive)
  (if (jls/agent-shell-corfu-active-p)
      (corfu-next)
    (comint-next-input 1)))

(defun jls/agent-shell-set-up-buffer ()
  "Set up prompt borders and Evil transitions in Agent Shell."
  (setq-local
   jls/agent-shell-input-borders-enabled t
   jls/rename-buffer-function #'jls/agent-shell-rename-buffer)
  ;; Transcripts are disabled (`agent-shell-transcript-file-path-function'
  ;; nil), so don't offer to save one when killing the buffer.
  (setq-local shell-maker-prompt-before-killing-buffer nil)
  ;; Scroll minimally rather than recentering point mid-window: the
  ;; default recentering leaves blank space below the prompt area after
  ;; jumps to the end of the buffer.  Clamp anything that still
  ;; overshoots, such as scroll-bar drags, which set the window start
  ;; directly.
  (setq-local scroll-conservatively 101)
  (add-hook
   'post-command-hook #'jls/agent-shell-clamp-scroll-below-prompt nil t)
  (add-hook 'jls/after-rename-buffer-hook
            #'jls/agent-shell-update-session-title-after-rename
            nil
            t)
  (face-remap-add-relative
   'comint-highlight-input 'jls/agent-shell-user-input)
  ;; Keep Agent Shell's @file completion unrestricted, but gate Comint's
  ;; ordinary filesystem completion behind double quotes.
  (setq-local
   completion-at-point-functions
   (mapcar
    (lambda (completion-function)
      (if (eq completion-function #'comint-completion-at-point)
          #'jls/agent-shell-ordinary-file-completion-at-point
        completion-function))
    completion-at-point-functions))
  (add-hook 'completion-at-point-functions
            #'jls/agent-shell-slash-command-completion
            nil
            t)
  (setq-local
   corfu-auto t
   corfu-auto-delay 0.05
   corfu-auto-prefix 1
   corfu-continue-commands
   (append
    '(jls/agent-shell-previous-completion-or-input
      jls/agent-shell-next-completion-or-input)
    corfu-continue-commands))
  (corfu-mode 1)
  ;; Evil Collection's Comint integration maps Return to `newline'.  Keep
  ;; multiline input on Shift-Return and submit ordinary Return instead.
  (when (fboundp 'evil-define-key)
    (evil-define-key
     'insert
     agent-shell-mode-map
     (kbd "RET")
     #'jls/agent-shell-submit-or-complete
     (kbd "<return>")
     #'jls/agent-shell-submit-or-complete
     (kbd "C-m")
     #'jls/agent-shell-submit-or-complete
     (kbd "<up>")
     #'jls/agent-shell-previous-completion-or-input
     (kbd "<down>")
     #'jls/agent-shell-next-completion-or-input))
  (add-hook
   'after-change-functions #'jls/agent-shell-follow-active-input
   nil t)
  (add-hook 'evil-insert-state-entry-hook
            #'jls/agent-shell-return-to-input-on-insert
            nil
            t)
  (add-hook 'evil-replace-state-entry-hook
            #'jls/agent-shell-return-to-input-on-insert
            nil
            t)
  (agent-shell-subscribe-to
   :shell-buffer (current-buffer)
   :event 'prompt-ready
   :on-event #'jls/agent-shell-go-to-ready-prompt)
  ;; With a persistent prompt, `prompt-ready' fires before resumed history is
  ;; replayed.  Re-style the restored inputs and position visible windows only
  ;; after that replay has settled.
  (agent-shell-subscribe-to
   :shell-buffer (current-buffer)
   :event 'session-restored
   :on-event #'jls/agent-shell-go-to-ready-prompt)
  (agent-shell-subscribe-to
   :shell-buffer (current-buffer)
   :event 'session-selected
   :on-event #'jls/agent-shell-record-session-selection)
  (jls/agent-shell-add-input-borders))

(defun jls/agent-shell-resize-input-borders (&optional _frame)
  "Resize input borders in all live Agent Shell buffers."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (derived-mode-p 'agent-shell-mode)
        (jls/agent-shell-refresh-input-borders)))))

(use-package
 agent-shell
 :ensure nil
 :demand t
 :hook
 ((agent-shell-mode . evil-local-mode)
  (agent-shell-mode . jls/agent-shell-set-up-buffer)
  (agent-shell-diff-mode . evil-local-mode)
  (agent-shell-viewport-edit-mode . evil-local-mode)
  (agent-shell-viewport-view-mode . evil-local-mode))
 :config
 (keymap-set
  agent-shell-mode-map
  "<remap> <self-insert-command>"
  #'jls/agent-shell-self-insert-command)
 (keymap-set
  agent-shell-mode-map "RET" #'jls/agent-shell-submit-or-complete)
 (keymap-set
  agent-shell-mode-map
  "<return>"
  #'jls/agent-shell-submit-or-complete)
 (keymap-set agent-shell-mode-map "S-<return>" #'newline)
 (keymap-set
  agent-shell-mode-map
  "<up>"
  #'jls/agent-shell-previous-completion-or-input)
 (keymap-set
  agent-shell-mode-map
  "<down>"
  #'jls/agent-shell-next-completion-or-input)

 (require 'agent-shell-pi)
 (advice-add
  #'agent-shell-pi-make-agent-config
  :filter-return #'jls/agent-shell-configure-bordered-prompt)
 ;; Shell Maker uses one on-disk input ring for every buffer made from the
 ;; same config.  Empty it after loading; a resumed session then repopulates
 ;; the ring while replaying that chat's transcript.
 (advice-add
  #'shell-maker--read-input-ring-history
  :after #'jls/agent-shell-reset-input-history)
 (advice-add
  #'agent-shell-submit :around #'jls/agent-shell-handle-local-command
  '((depth . -100)))
 (advice-add
  #'shell-maker-submit
  :before #'jls/agent-shell-finish-active-input)
 (advice-add
  #'shell-maker-submit
  :after #'jls/agent-shell-style-last-submitted-input)
 (advice-add
  #'agent-shell--display-session-options
  :around #'jls/agent-shell-hide-options-when-resuming)
 (advice-add
  #'agent-shell--update-fragment
  :around #'jls/agent-shell-hide-command-fragment)
 (advice-add
  #'agent-shell--update-fragment
  :around #'jls/agent-shell-follow-streaming-output)
 ;; shell-maker has its own output filter and does not run
 ;; `comint-output-filter-functions'.
 (advice-add
  #'shell-maker--output-filter
  :after #'jls/agent-shell-add-input-borders)
 (add-hook
  'window-size-change-functions
  #'jls/agent-shell-resize-input-borders)
 (setq
  ;; Use the bordered prompt instead of chat-style Me/agent turn labels.
  agent-shell-chat-mode-enabled nil
  ;; Starting or restoring a shell should not attach the file that happened
  ;; to be current in the invoking buffer.
  agent-shell-context-sources nil
  agent-shell-cwd-function #'jls/agent-shell-cwd
  agent-shell-persistent-prompt-enabled t
  agent-shell-pi-acp-command '("pi-acp")
  agent-shell-session-restore-verbosity 'full
  agent-shell-transcript-file-path-function nil))

(use-package
 corfu
 :ensure nil
 :demand t
 :bind
 (:map
  corfu-map
  ("RET" . nil)
  ("<return>" . nil)
  ("C-m" . nil)
  ("TAB" . corfu-complete)
  ([tab] . corfu-complete)))

(use-package
 evil-collection
 :ensure nil
 :after (evil agent-shell)
 :config (evil-collection-init 'agent-shell))

(provide 'jls-agent-shell)
;;; jls-agent-shell.el ends here
