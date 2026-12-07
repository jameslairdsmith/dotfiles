;;; jls-folding.el --- Tree-sitter-backed code folding -*- lexical-binding: t; -*-

;;; Commentary:
;; Use Tree-sitter as the common structural folding backend.  Major modes such
;; as ESS and Emacs Lisp retain their existing editing behaviour while gaining
;; a buffer-local Tree-sitter parser for folding.

;;; Code:

(defun jls/treesit-create-parser (language)
  "Create a buffer-local Tree-sitter parser for LANGUAGE when available."
  (when (and (treesit-available-p)
             (treesit-language-available-p language))
    (treesit-parser-create language)))

(defun jls/treesit-fold-setup (language)
  "Set up Tree-sitter folding using LANGUAGE in the current buffer."
  (jls/treesit-create-parser language)
  (when (and (treesit-parser-list) (treesit-fold-usable-mode-p))
    (treesit-fold-mode 1)
    (treesit-fold-indicators-mode 1)))

(defun jls/treesit-fold-setup-elisp ()
  "Set up Tree-sitter folding in an Emacs Lisp buffer."
  (jls/treesit-fold-setup 'elisp))

(defun jls/treesit-fold-setup-r ()
  "Set up Tree-sitter folding in an R buffer."
  (jls/treesit-fold-setup 'r))

(defun jls/treesit-fold-setup-nix ()
  "Set up Tree-sitter folding in a Nix buffer."
  (jls/treesit-fold-setup 'nix))

(use-package
 treesit-fold
 :ensure nil
 :demand t
 :hook
 ((emacs-lisp-mode . jls/treesit-fold-setup-elisp)
  (ess-r-mode . jls/treesit-fold-setup-r)
  (nix-ts-mode . jls/treesit-fold-setup-nix))
 :config (require 'treesit-fold-indicators)
 ;; treesit-fold handles defuns and defmacros specially.  Treat every other
 ;; multi-line Elisp list as a foldable s-expression as well.
 (setf (alist-get
        'list
        (alist-get 'emacs-lisp-mode treesit-fold-range-alist))
       #'treesit-fold-range-seq)
 ;; The current R grammar calls brace-delimited blocks `braced_expression';
 ;; treesit-fold 0.2.1 still expects the former `brace_list' node name.
 (setf (alist-get 'ess-r-mode treesit-fold-range-alist)
       '((braced_expression . treesit-fold-range-seq)))
 (with-eval-after-load 'evil
   (evil-define-key
    'normal treesit-fold-mode-map (kbd "z") #'treesit-fold-toggle))
 (global-treesit-fold-mode 1) (global-treesit-fold-indicators-mode 1)
 ;; Buffers can exist before this module is loaded, in which case their major
 ;; mode hooks have already run.  Bring those buffers into the same state.
 (dolist (buffer (buffer-list))
   (with-current-buffer buffer
     (cond
      ((derived-mode-p 'emacs-lisp-mode)
       (jls/treesit-fold-setup-elisp))
      ((derived-mode-p 'ess-r-mode)
       (jls/treesit-fold-setup-r))
      ((derived-mode-p 'nix-ts-mode)
       (jls/treesit-fold-setup-nix))))))

(provide 'jls-folding)
;;; jls-folding.el ends here
