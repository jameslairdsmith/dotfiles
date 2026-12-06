;;; jls-forge.el --- Project Forge issue sidebar -*- lexical-binding: t; -*-

;;; Commentary:
;; Add a repository-scoped Forge issue list to each project sidebar.  Keep the
;; list in the shared Treemacs/Ibuffer side window and open selected issues in
;; an ordinary editor window.

;;; Code:

(require 'auth-source)
(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(declare-function evil-collection-init "evil-collection"
                  (&optional modes))
(declare-function evil-define-minor-mode-key "evil-core")
(declare-function forge-get-repository "forge-repo"
                  (repository &optional remote demand))
(declare-function forge-pull "forge-commands" ())
(declare-function forge-topic-at-point "forge-topic" ())
(declare-function forge-topic-setup-buffer "forge-topic" (topic))
(declare-function forge-topics-setup-buffer "forge-topics"
                  (&optional
                   repository specification &rest parameters))
(declare-function jls/configure-project-sidebar-buffer "jls-ibuffer"
                  ())
(declare-function jls/current-project-root "jls-projects" ())
(declare-function jls/ibuffer-find-preview-window "jls-ibuffer" ())
(declare-function jls/project-sidebar-window "jls-ibuffer" ())
(declare-function jls/project-sidebar-window-for-buffer "jls-ibuffer"
                  (buffer))

(defvar forge-add-default-bindings)
(defvar jls/forge-sidebar-mode)
(defvar magit-post-refresh-hook)

(cl-defun
 jls/auth-source-github-cli-search
 (&rest spec &key backend type host user port &allow-other-keys)
 "Search GitHub CLI credentials for a Forge token.

HOST is Forge's API host and USER is Ghub's package-qualified login.  Return an
Auth-Source result only for a USER ending in `^forge'."
 (ignore spec)
 (cl-assert
  (or (null type) (eq type (eieio-oref backend 'type)))
  t
  "Invalid GitHub CLI Auth-Source search")
 (when (and (stringp host)
            (stringp user)
            (string-match "\\`\\(.+\\)\\^forge\\'" user))
   (let* ((username (match-string 1 user))
          (hostname (string-remove-prefix "api." host))
          (program (executable-find "gh")))
     (when program
       (with-temp-buffer
         (when (zerop
                (process-file program
                              nil
                              (current-buffer)
                              nil
                              "auth"
                              "token"
                              "--hostname"
                              hostname))
           (let ((token (string-trim (buffer-string))))
             (unless (string-empty-p token)
               (list
                (list
                 :host host
                 :user username
                 :port port
                 :secret (lambda () token)))))))))))

(defvar jls/auth-source-github-cli-backend
  (auth-source-backend
   :source "."
   :type 'github-cli
   :search-function #'jls/auth-source-github-cli-search)
  "Auth-Source backend which obtains Forge tokens from GitHub CLI.")

(defun jls/auth-source-github-cli-backend-parse (entry)
  "Return the GitHub CLI Auth-Source backend for matching ENTRY."
  (when (eq entry 'github-cli)
    (auth-source-backend-parse-parameters
     entry jls/auth-source-github-cli-backend)))

(add-hook
 'auth-source-backend-parser-functions
 #'jls/auth-source-github-cli-backend-parse)
(add-to-list 'auth-sources 'github-cli)

(defvar-keymap jls/forge-sidebar-mode-map
  :doc
  "Keymap for a Forge issue list displayed in the project sidebar."
  "RET"
  #'jls/forge-visit-sidebar-topic
  "<return>"
  #'jls/forge-visit-sidebar-topic
  "B"
  #'forge-pull
  "q"
  #'ignore)

(defun jls/forge-sidebar-after-refresh ()
  "Remove redundant list chrome after refreshing a Forge sidebar."
  (when jls/forge-sidebar-mode
    (setq-local header-line-format nil)))

(define-minor-mode jls/forge-sidebar-mode
  "Display a Forge issue list as a persistent project sidebar."
  :init-value nil
  :lighter nil
  :keymap
  jls/forge-sidebar-mode-map
  (if jls/forge-sidebar-mode
      (progn
        (setq-local header-line-format nil)
        (setq-local truncate-lines t)
        (add-hook
         'magit-post-refresh-hook #'jls/forge-sidebar-after-refresh
         nil t))
    (remove-hook
     'magit-post-refresh-hook #'jls/forge-sidebar-after-refresh
     t)))

(defun jls/forge-visit-sidebar-topic ()
  "Visit the Forge topic at point in an ordinary editor window."
  (interactive)
  (let ((topic (forge-topic-at-point)))
    (unless topic
      (user-error "No Forge topic at point"))
    (if-let ((window (jls/ibuffer-find-preview-window)))
        (progn
          (select-window window)
          (forge-topic-setup-buffer topic))
      (user-error "There is no ordinary window available"))))

(defun jls/display-project-forge-in-sidebar (buffer _alist)
  "Display sidebar Forge BUFFER in its assigned project side window."
  (when (buffer-local-value 'jls/forge-sidebar-mode buffer)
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
       "This Forge issue list belongs to an inactive project sidebar"))))

(defun jls/forge-current-project-repository ()
  "Return the tracked Forge repository for the current project, if any."
  (when-let ((root (jls/current-project-root)))
    (let ((default-directory root))
      (forge-get-repository :tracked?))))

(defun jls/open-project-forge-tab ()
  "Add the current project's Forge issue list to its sidebar tabs.

Do nothing during automatic dashboard setup when Forge does not yet track the
repository.  When called interactively, report that situation to the user."
  (interactive)
  (require 'forge)
  (if-let ((repository (jls/forge-current-project-repository)))
      (if-let ((window (jls/project-sidebar-window)))
          (let ((original-buffer (window-buffer window))
                (dedicated (window-dedicated-p window)))
            (set-window-dedicated-p window nil)
            (unwind-protect
                (with-selected-window window
                  (let ((forge-buffer
                         (forge-topics-setup-buffer
                          repository
                          nil
                          :type 'issue)))
                    (with-current-buffer forge-buffer
                      (jls/forge-sidebar-mode 1)
                      (jls/configure-project-sidebar-buffer))
                    (let ((buffers
                           (append
                            (seq-remove
                             (lambda (buffer)
                               (or (not (buffer-live-p buffer))
                                   (eq buffer forge-buffer)))
                             (window-parameter
                              window 'jls/project-sidebar-buffers))
                            (list forge-buffer))))
                      (set-window-parameter
                       window 'jls/project-sidebar-buffers buffers)
                      (set-window-parameter
                       window 'tab-line-buffers buffers))
                    (set-window-buffer window original-buffer)
                    (set-window-parameter window 'tab-line-cache nil)
                    (force-mode-line-update t)))
              (when (window-live-p window)
                (set-window-dedicated-p window dedicated))))
        (user-error
         "There is no project sidebar in the current workspace"))
    (when (called-interactively-p 'interactive)
      (user-error
       "Forge does not yet track the current project's repository"))))

(use-package
 forge
 :ensure nil
 :after magit
 :defer t
 :init (setq forge-add-default-bindings nil)
 :config (evil-collection-init 'forge)
 (add-to-list
  'display-buffer-alist
  '("\\`\\*forge-topics: .*\\*\\'"
    (jls/display-project-forge-in-sidebar))))

(with-eval-after-load 'evil
  (evil-define-minor-mode-key
   '(normal motion)
   'jls/forge-sidebar-mode
   (kbd "RET")
   #'jls/forge-visit-sidebar-topic
   (kbd "B")
   #'forge-pull
   "q"
   #'ignore))

(provide 'jls-forge)
;;; jls-forge.el ends here
