;;; jls-agent-shell.el --- Agent Shell task configuration -*- lexical-binding: t; -*-

;;; Commentary:
;; Agent Shell configuration shared by full editor sessions and the dedicated
;; terminal profile.

;;; Code:

(use-package
 agent-shell
 :ensure nil
 :demand t
 :hook
 ((agent-shell-mode . evil-local-mode)
  (agent-shell-diff-mode . evil-local-mode)
  (agent-shell-viewport-edit-mode . evil-local-mode)
  (agent-shell-viewport-view-mode . evil-local-mode))
 :config
 ;; Work around an agent-shell/shell-maker mode-generation regression.  The
 ;; generated mode treats its keymap as a function, and RET falls through to
 ;; `comint-send-input' rather than submitting through shell-maker.
 (define-derived-mode
  agent-shell-mode comint-mode "agent" "Major mode for Agent Shell.")
 (keymap-set agent-shell-mode-map "RET" #'shell-maker-submit)
 (keymap-set agent-shell-mode-map "<return>" #'shell-maker-submit)
 (keymap-set agent-shell-mode-map "S-<return>" #'newline)

 (require 'agent-shell-pi)
 (setq agent-shell-pi-acp-command '("pi-acp")))

(use-package
 evil-collection
 :ensure nil
 :after (evil agent-shell)
 :config (evil-collection-init 'agent-shell))

(provide 'jls-agent-shell)
;;; jls-agent-shell.el ends here
