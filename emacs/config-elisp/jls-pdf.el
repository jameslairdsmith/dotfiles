;;; jls-pdf.el --- PDF reading configuration -*- lexical-binding: t; -*-

;;; Commentary:
;; Read and navigate PDF documents with pdf-tools, pdf-keynav, and Evil.

;;; Code:

(defun jls/pdf-retarget-page-overlay (window)
  "Attach the PDF page overlay to the WINDOW now displaying its buffer.
The tab and buffer movement commands can show a PDF in a different window
while `image-mode' retains the overlay's previous window restriction."
  (when (and (window-live-p window)
             (with-current-buffer (window-buffer window)
               (derived-mode-p 'pdf-view-mode)))
    (with-current-buffer (window-buffer window)
      (when-let* ((winprops (image-mode-winprops window))
                  (overlay (cdr (assq 'overlay winprops))))
        (overlay-put overlay 'window window)))))

(defun jls/pdf-enable-keynav-in-window (window)
  "Enable PDF keyboard navigation once WINDOW has a rendered page."
  (when (and (window-live-p window)
             (with-current-buffer (window-buffer window)
               (derived-mode-p 'pdf-view-mode)))
    (with-selected-window window
      (with-current-buffer (window-buffer window)
        (when (and (> (pdf-view-current-page window) 0)
                   (not pdf-keynav-minor-mode))
          (pdf-keynav-minor-mode 1))))))

(defun jls/pdf-enable-keynav-when-visible (buffer)
  "Enable PDF keyboard navigation when BUFFER is visible."
  (when (buffer-live-p buffer)
    (when-let ((window (get-buffer-window buffer t)))
      (jls/pdf-enable-keynav-in-window window))))

(defun jls/pdf-track-display-window ()
  "Set up display-window handling for the current PDF."
  (add-hook
   'window-buffer-change-functions #'jls/pdf-retarget-page-overlay
   nil t)
  (add-hook
   'window-buffer-change-functions #'jls/pdf-enable-keynav-in-window
   nil t)
  ;; `pdf-view-mode-hook' runs before pdf-tools assigns the initial page.
  (run-with-idle-timer 0 nil #'jls/pdf-enable-keynav-when-visible
                       (current-buffer)))

(use-package
 pdf-tools
 :ensure nil
 :demand t
 :mode ("\\.pdf\\'" . pdf-view-mode)
 :hook
 ((pdf-view-mode . evil-local-mode)
  (pdf-view-mode . jls/pdf-track-display-window)
  (pdf-view-mode . tab-line-mode))
 :init (setq-default pdf-view-display-size 'fit-width)
 :config
 ;; Nix supplies the native epdfinfo server; only activate the Emacs modes.
 ;; Load their definitions explicitly because Nix does not use package.el's
 ;; generated package autoloads.
 (mapc
  #'require
  '(pdf-annot
    pdf-cache
    pdf-history
    pdf-isearch
    pdf-links
    pdf-misc
    pdf-occur
    pdf-outline
    pdf-sync))
 (pdf-tools-install-noverify)
 (with-eval-after-load 'evil-collection
   (evil-collection-init '((pdf pdf-view)))))

(defvar-local jls/pdf-keynav-visual-selection-p nil
  "Non-nil while an Evil-style pdf-keynav selection is active.")

(defun jls/pdf-keynav-visual-start ()
  "Start an Evil-style pdf-keynav selection at the cursor."
  (interactive)
  (pdf-keynav-transient-mark-mode 1)
  (pdf-keynav-set-mark-command)
  (setq jls/pdf-keynav-visual-selection-p t)
  (message "-- PDF VISUAL --"))

(defun jls/pdf-keynav-visual-line ()
  "Select the current PDF line in the style of Evil's `V'."
  (interactive)
  (pdf-keynav-transient-mark-mode 1)
  (pdf-keynav-select-line)
  (setq jls/pdf-keynav-visual-selection-p t)
  (message "-- PDF VISUAL LINE --"))

(defun jls/pdf-keynav-visual-cancel ()
  "Cancel the current Evil-style pdf-keynav selection."
  (interactive)
  (when jls/pdf-keynav-visual-selection-p
    (pdf-keynav-deactivate-mark)
    (setq jls/pdf-keynav-visual-selection-p nil))
  (message "PDF visual selection cancelled"))

(defun jls/pdf-keynav-visual-yank ()
  "Copy the current Evil-style pdf-keynav selection."
  (interactive)
  (unless jls/pdf-keynav-visual-selection-p
    (user-error "No PDF visual selection is active"))
  (call-interactively #'pdf-keynav-kill-ring-save)
  (setq jls/pdf-keynav-visual-selection-p nil))

(defun jls/pdf-keynav-visual-toggle ()
  "Toggle an Evil-style pdf-keynav selection."
  (interactive)
  (if jls/pdf-keynav-visual-selection-p
      (jls/pdf-keynav-visual-cancel)
    (jls/pdf-keynav-visual-start)))

(use-package
 pdf-keynav
 :ensure nil
 :after evil
 :init (setq pdf-keynav-start-with-pointer-as-cursor nil)
 :config
 (evil-define-minor-mode-key
  '(motion normal)
  'pdf-keynav-minor-mode
  (kbd "h")
  #'pdf-keynav-backward-char
  (kbd "j")
  #'pdf-keynav-next-line
  (kbd "k")
  #'pdf-keynav-previous-line
  (kbd "l")
  #'pdf-keynav-forward-char
  (kbd "w")
  #'pdf-keynav-forward-word
  (kbd "b")
  #'pdf-keynav-backward-word
  (kbd "0")
  #'pdf-keynav-beginning-of-line
  (kbd "$")
  #'pdf-keynav-end-of-line
  (kbd "(")
  #'pdf-keynav-backward-sentence
  (kbd ")")
  #'pdf-keynav-forward-sentence
  (kbd "{")
  #'pdf-keynav-backward-paragraph
  (kbd "}")
  #'pdf-keynav-forward-paragraph
  (kbd "g g")
  #'pdf-view-first-page
  (kbd "G")
  #'pdf-view-last-page)
 (evil-define-minor-mode-key
  'normal
  'pdf-keynav-minor-mode
  (kbd "v")
  #'jls/pdf-keynav-visual-toggle
  (kbd "V")
  #'jls/pdf-keynav-visual-line
  (kbd "y")
  #'jls/pdf-keynav-visual-yank
  (kbd "<escape>")
  #'jls/pdf-keynav-visual-cancel)
 (with-eval-after-load 'jls-window-management
   (evil-define-minor-mode-key
    '(normal motion)
    'pdf-keynav-minor-mode
    (kbd "SPC")
    jls/leader-map)))

(provide 'jls-pdf)
;;; jls-pdf.el ends here
