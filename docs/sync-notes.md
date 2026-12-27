# Synchro voix / image

Mesure du 27/12/2026 : bips toutes les 5 s joués sur les haut-parleurs du MacBook, enregistrés avec le RØDE pendant 58 s (`VO --sync-probe`).

- Décalage : 2,9 ms au premier bip, 8,1 ms au dernier. Limite : 33 ms.
- Image attendue et image lue après 57,8 s : 0,2 ms d'écart.
- Dérive d'environ 0,1 ms par seconde entre les horloges. Elle repart de zéro à chaque bloc, car chaque repère est pris sur l'horloge machine dans la vidéo et dans le fichier.
- La mesure compte aussi le trajet du son dans l'air. Le décalage visuel de l'écran n'est pas mesuré.
