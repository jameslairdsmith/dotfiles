;;; jls-core.el --- Shared Emacs configuration -*- lexical-binding: t; -*-

;;; Commentary:
;; Configuration shared by every interactive Emacs session profile.

;;; Code:

;; macOS modifier keys (Mac port): Command = super, Option = meta.
(setq mac-command-modifier 'super)
(setq mac-option-modifier 'meta)

(setq inhibit-startup-message t)
(setq visible-bell t)
(show-paren-mode 1)
(setq make-backup-files nil)

(declare-function project--ensure-read-project-list "project")
(declare-function project--write-project-list "project")
(declare-function project-remember-projects-under "project" (directory))
(defvar project--list)

(defun jls/normalise-project-root (root)
  "Return ROOT as an abbreviated absolute directory name."
  (file-name-as-directory
   (abbreviate-file-name (expand-file-name root))))

(defun jls/normalise-known-projects ()
  "Canonicalise and deduplicate project.el's remembered project roots.

Preserve their existing order and write the project list only when it changes."
  (require 'project)
  (project--ensure-read-project-list)
  (let ((seen (make-hash-table :test #'equal))
        normalised)
    (dolist (entry project--list)
      (let ((root (jls/normalise-project-root (car entry))))
        (unless (gethash root seen)
          (puthash root t seen)
          (push (cons root (cdr entry)) normalised))))
    (setq normalised (nreverse normalised))
    (unless (equal project--list normalised)
      (setq project--list normalised)
      (project--write-project-list))))

(defun jls/remember-projects-under (directory)
  "Canonicalise known projects, then remember projects under DIRECTORY."
  (jls/normalise-known-projects)
  (project-remember-projects-under directory)
  ;; Protect against project backends which return roots in another form.
  (jls/normalise-known-projects))

(defun jls/hide-terminal-menu-bar (frame)
  "Hide the menu bar in terminal FRAME, leaving graphical frames unchanged."
  (unless (display-graphic-p frame)
    (set-frame-parameter frame 'menu-bar-lines 0)))

(jls/hide-terminal-menu-bar (selected-frame))
(add-hook 'after-make-frame-functions #'jls/hide-terminal-menu-bar)

(defun jls/keyboard-escape-quit-adv (fun)
  "Around advice for `keyboard-escape-quit' FUN: keep window config."
  (let ((buffer-quit-function (or buffer-quit-function #'ignore)))
    (funcall fun)))

(advice-add
 #'keyboard-escape-quit
 :around #'jls/keyboard-escape-quit-adv)

(global-set-key (kbd "<escape>") #'keyboard-escape-quit)

(defvar jls/save-buffer-dispatch nil
  "Alist mapping a major mode to a function that saves its buffers.
Each mode's config registers an entry; `jls/save-buffer' dispatches on it.")

(defun jls/save-buffer ()
  "Save the current buffer using a mode-specific saver when available.
Look up `major-mode' in `jls/save-buffer-dispatch'; fall back to plain
`save-buffer' if no specific saver is registered."
  (interactive)
  (let ((saver (alist-get major-mode jls/save-buffer-dispatch)))
    (if saver
        (funcall saver)
      (save-buffer))))

(global-set-key (kbd "s-s") #'jls/save-buffer)

(defvar-local jls/rename-buffer-function nil
  "Optional function used to rename the current buffer.
The function receives the requested name and whether it must be unique.  A
major mode can set this when renaming requires additional internal state.")

(defvar-local jls/after-rename-buffer-hook nil
  "Hook run after a buffer has been renamed through a JLS command.")

(defun jls/rename-buffer-to (name &optional unique)
  "Rename the current buffer to NAME, making it UNIQUE when requested.
Use `jls/rename-buffer-function' when the major mode supplies one, then run
`jls/after-rename-buffer-hook'."
  (if jls/rename-buffer-function
      (funcall jls/rename-buffer-function name unique)
    (rename-buffer name unique))
  (run-hooks 'jls/after-rename-buffer-hook)
  (buffer-name))

(defun jls/rename-buffer-manually ()
  "Rename the current buffer interactively, then run mode-specific actions."
  (interactive)
  (call-interactively
   (or (command-remapping #'rename-buffer) #'rename-buffer))
  (run-hooks 'jls/after-rename-buffer-hook))

(defun jls/copy-region (begin end)
  "Copy the region from BEGIN to END, including to the macOS clipboard."
  (interactive "r")
  (kill-ring-save begin end)
  (unless (display-graphic-p)
    (call-process-region begin end "/usr/bin/pbcopy")))

(global-set-key (kbd "s-c") #'jls/copy-region)
(global-set-key (kbd "s-v") #'yank)
(global-set-key (kbd "s-x") #'kill-region)
(global-set-key (kbd "s-z") #'undo)
(global-set-key (kbd "s-p") #'execute-extended-command)
(global-set-key (kbd "s-<return>") #'eval-defun)

(provide 'jls-core)
;;; jls-core.el ends here
