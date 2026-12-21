;;; jls-magit.el --- Magit task configuration -*- lexical-binding: t; -*-

;;; Commentary:
;; Magit, its local Evil bindings, and commit-message generation.  This module
;; is sufficient for both full editor sessions and the dedicated Magit profile.

;;; Code:

(require 'project)
(require 'subr-x)

(declare-function jls/current-project-root "jls-projects")
(declare-function
 magit-get-mode-buffer "magit-mode" (mode &optional value frame))

(use-package
 transient
 :ensure nil
 :defer t
 :config
 (dolist (key '("<escape>" "ESC"))
   (keymap-set transient-base-map key #'transient-quit-one)))

(defun jls/magit-kill-commit-diff ()
  "Kill the temporary Magit diff shown while writing a commit message."
  (when-let ((buffer
              (ignore-error magit-outside-git-repo
                (magit-get-mode-buffer 'magit-diff-mode))))
    ;; Killing the buffer also removes it from every window's buffer history,
    ;; so `tab-line-tabs-fixed-window-buffers' cannot add it back as a tab.
    (kill-buffer buffer)))

(defun jls/git-commit-setup-evil ()
  "Enable Evil and configure cleanup in a Git commit buffer."
  (evil-local-mode 1)
  (evil-local-set-key 'normal (kbd "Z Z") #'with-editor-finish)
  (evil-local-set-key 'normal (kbd "Z Q") #'with-editor-cancel)
  (add-hook
   'with-editor-post-finish-hook #'jls/magit-kill-commit-diff nil t)
  (add-hook
   'with-editor-post-cancel-hook #'jls/magit-kill-commit-diff nil t))

(use-package
 evil-collection
 :ensure nil
 :demand t
 :hook
 ((magit-mode . evil-local-mode)
  (git-commit-setup . jls/git-commit-setup-evil))
 :config (evil-collection-init 'magit))

(with-eval-after-load 'magit
  (evil-collection-define-key
   'normal
   'magit-mode-map
   "z" #'magit-section-toggle)
  (evil-collection-define-key
   'normal
   'magit-status-mode-map
   "q" #'jls/magit-quit))

(defvar jls/quick-magit-session nil
  "Whether this Emacs process is dedicated to a quick Magit session.")

(defvar jls/quick-magit-directory nil
  "Repository directory of the current quick Magit session.")

(defun jls/git-worktree-from-gitdir (gitdir)
  "Return the worktree associated with GITDIR, when it can be inferred."
  (cond
   ((equal (file-name-nondirectory (directory-file-name gitdir)) ".git")
    (file-name-directory (directory-file-name gitdir)))
   ((file-readable-p (expand-file-name "gitdir" gitdir))
    (with-temp-buffer
      (insert-file-contents (expand-file-name "gitdir" gitdir))
      (file-name-directory
       (directory-file-name (string-trim (buffer-string))))))))

(defun jls/git-commit-use-worktree-directory ()
  "Restore the worktree before setting up a Git commit buffer."
  (when-let ((worktree
              (or (and jls/quick-magit-session
                       jls/quick-magit-directory)
                  (jls/git-worktree-from-gitdir default-directory))))
    (setq default-directory worktree)))

(with-eval-after-load 'git-commit
  (advice-add
   #'git-commit-setup
   :before #'jls/git-commit-use-worktree-directory))

(defun jls/magit-quit ()
  "Quit Magit, closing Emacs during a quick Magit session."
  (interactive)
  (if jls/quick-magit-session
      (save-buffers-kill-terminal)
    (magit-mode-bury-buffer)))

(defun jls/magit ()
  "Show Magit status for the current project when there is one.

With a prefix argument, retain `magit-status' standard prompting behaviour."
  (interactive)
  (let ((project-root
         (unless current-prefix-arg
           (if (fboundp #'jls/current-project-root)
               (jls/current-project-root)
             (when-let ((project (project-current)))
               (project-root project))))))
    (if project-root
        (magit-status project-root)
      (call-interactively #'magit-status))))

(use-package
 diff-hl
 :ensure nil
 :demand t
 :custom
 (diff-hl-side 'right)
 (diff-hl-show-staged-changes nil)
 (diff-hl-highlight-reference-function nil)
 :config
 (require 'diff-hl-flydiff)
 (global-diff-hl-mode 1)
 (diff-hl-flydiff-mode 1))

(use-package
 magit
 :ensure nil
 :commands magit-status
 :bind ("s-m" . magit-status)
 :custom
 (git-commit-cd-to-toplevel t)
 (magit-display-buffer-function
  #'magit-display-buffer-same-window-except-diff-v1))

(with-eval-after-load 'magit-status
  (defalias 'magit #'jls/magit))

(defun jls/gptel-gemini-api-key ()
  "Read the Gemini API key from its private configuration file."
  (let ((key
         (with-temp-buffer
           (insert-file-contents "~/.config/google-gemini/api-key")
           (string-trim (buffer-string)))))
    (if (string-empty-p key)
        (user-error "The Gemini API key file is empty")
      key)))

(use-package
 gptel
 :ensure nil
 :defer t
 :config
 (require 'gptel-gemini)
 (setq
  gptel-include-reasoning nil
  gptel-model 'gemini-2.5-flash
  gptel-backend
  (gptel-make-gemini
   "Gemini"
   :stream t
   :key #'jls/gptel-gemini-api-key)))

(defun jls/gptel-magit-generate-message (buffer)
  "Generate a commit message and insert it into BUFFER."
  (require 'gptel-magit)
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (gptel-magit--generate
       (lambda (message)
         (when (buffer-live-p buffer)
           (with-current-buffer buffer
             (save-excursion
               (goto-char (point-min))
               (insert message)))))))
    (message "gptel-magit: Generating commit message...")))

(defun jls/gptel-magit-generate-message-if-empty ()
  "Generate a commit message when the commit buffer has no message."
  (unless (git-commit-buffer-message)
    (run-at-time
     0
     nil
     #'jls/gptel-magit-generate-message
     (current-buffer))))

(use-package
 gptel-magit
 :ensure nil
 :after magit
 :hook
 (git-commit-setup . jls/gptel-magit-generate-message-if-empty)
 :config (gptel-magit-install))

(provide 'jls-magit)
;;; jls-magit.el ends here
