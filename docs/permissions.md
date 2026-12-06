# CherryHud — macOS permissions

Ce document liste les permissions macOS utilisées par CherryHud, pourquoi, et
ce qui se passe si l'utilisateur les refuse.

## Screen Recording (Écran) — requise
Nécessaire à l'affichage du FPS et à la détection de fenêtre de jeu
(`CGPreflightScreenCaptureAccess` / `SCShareableContent`).
- Demandée au premier lancement si non accordée.
- Refus = le FPS et le mode jeu automatique restent désactivés ; le reste
  du HUD (températures, CPU, RAM) fonctionne toujours.
- Re-autoriser après signature ad-hoc : Réglages Système → Confidentialité
  et sécurité → Enregistrement de l'écran → CherryHud → activer.

## Notifications (F3, 0.3.0+)
CherryHud peut envoyer une notification macOS quand une température dépasse un
seuil configurable. La permission est demandée à la première alerte levée.
Refus = alertes internes actives (événements), notifications silencieuses
(dégradation documentée, aucun crash).
