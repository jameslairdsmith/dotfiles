;;; jls-editing-markdown.el --- Markdown editing configuration -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep Markdown Modern available for experimentation, but use markdown-mode
;; for Markdown, R Markdown, and Quarto documents for now.

;;; Code:

(use-package
 markdown-modern
 :ensure nil
 :disabled t
 :mode ("\\.md\\'" . markdown-modern-mode))

(use-package
 markdown-mode
 :ensure nil
 :mode
 (("\\.md\\'" . markdown-mode)
  ("\\.[RrQq]md\\'" . markdown-mode)))

(provide 'jls-editing-markdown)
;;; jls-editing-markdown.el ends here
