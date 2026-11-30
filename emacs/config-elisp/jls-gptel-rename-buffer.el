;;; jls-gptel-rename-buffer.el --- Name buffers with gptel -*- lexical-binding: t; -*-

;;; Commentary:
;; Generate a concise name for the current buffer from its contents.  This is
;; an explicit command only: no hooks rename buffers automatically.

;;; Code:

(require 'gptel)
(require 'subr-x)

(defconst jls/gptel-rename-buffer-system-prompt
  (concat
   "Generate a concise Emacs buffer name that describes the supplied "
   "contents. Use two to six words. Return only the name: no quotation "
   "marks, Markdown, explanation, or trailing punctuation.")
  "System prompt used to generate buffer names.")

(defun jls/gptel-rename-buffer--clean-name (response)
  "Turn gptel RESPONSE into a valid single-line buffer name."
  (let* ((first-line (car (split-string (string-trim response) "\n" t)))
         (without-markup
          (and first-line
               (string-trim first-line "[[:space:]`\"']+"
                            "[[:space:]`\"'[:punct:]]+"))))
    (and without-markup
         (replace-regexp-in-string "[[:space:]]+" " " without-markup))))

(defun jls/gptel-rename-buffer--finish (buffer response info)
  "Rename BUFFER from gptel RESPONSE, reporting errors from INFO."
  (cond
   ((not (buffer-live-p buffer))
    (message "gptel rename: The original buffer no longer exists"))
   ((not (stringp response))
    (message "gptel rename failed: %s"
             (or (plist-get info :error) "no response")))
   ((let ((name (jls/gptel-rename-buffer--clean-name response)))
      (if (string-empty-p (or name ""))
          (message "gptel rename failed: Gemini returned an empty name")
        (with-current-buffer buffer
          (jls/rename-buffer-to name t))
        (message "Renamed buffer to %s" (buffer-name buffer)))))))

(defun jls/gptel-rename-buffer ()
  "Ask gptel to rename the current buffer based on its contents.

This changes only the Emacs buffer name; it never renames a visited file."
  (interactive)
  (let ((buffer (current-buffer))
        (contents
         (save-restriction
           (widen)
           (buffer-substring-no-properties (point-min) (point-max)))))
    (when (string-empty-p (string-trim contents))
      (user-error "Cannot name an empty buffer"))
    (gptel-request
        contents
      :system jls/gptel-rename-buffer-system-prompt
      :context nil
      :stream nil
      :callback
      (lambda (response info)
        (jls/gptel-rename-buffer--finish buffer response info)))
    (message "gptel rename: Generating a name for %s..." (buffer-name))))

(provide 'jls-gptel-rename-buffer)
;;; jls-gptel-rename-buffer.el ends here
