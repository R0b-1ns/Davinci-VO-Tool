# VO

App Mac pour enregistrer une voix off sur un montage DaVinci Resolve, bloc par bloc, en voyant la vidéo. Le son peut être nettoyé par Cleanvoice, puis il est posé sur une nouvelle piste.

Il faut macOS 15 ou plus récent, DaVinci Resolve Studio 21.1 et, pour installer, Xcode.

## Installer

```bash
packaging/build.sh && packaging/install.sh
```

Dans Resolve : `Workspace > Scripts > VO`. Si l'entrée n'apparaît pas, redémarre Resolve. L'app s'ouvre aussi depuis `~/Applications`.

## Utiliser

1. Dans Resolve, ouvre la timeline. Pose In et Out pour ne prendre qu'un passage.
2. Lance VO. L'aperçu s'exporte pendant que tu colles ton texte ou importes un `.txt`. **Une ligne vide sépare deux blocs.** Le texte ne se modifie plus après « Continuer ».
3. Choisis ton micro et vérifie que la barre bouge.
4. **REC**, puis parle après le décompte.

| Touche | Effet |
|---|---|
| Espace | Bloc suivant |
| R | Reprendre ce bloc |
| Échap | Arrêter |

Pour refaire un ancien bloc, choisis-le à droite puis REC. Le bouton « Blocs » masque la liste.

« Retour micro » te fait entendre ta voix dans ton casque (filaire de préférence : le Bluetooth ajoute du retard). L'enregistrement ne change pas. Il est coupé à chaque lancement, si la sortie son change, et refusé sur les haut-parleurs du Mac. « Son vidéo » demande aussi un casque, sinon le micro reprend le son.

5. **Terminer…**, puis « Nettoyer et poser la VO » (Cleanvoice, minutes facturées affichées avant) ou « Poser le son brut » (gratuit).

La VO arrive sur une nouvelle piste « VO ». Tes pistes ne sont pas modifiées. Si tu poses une deuxième fois, l'ancienne piste VO est coupée, pas supprimée. Un bloc plus long que sa place va sur une piste « VO 2 ».

Quitter l'app pendant l'export l'arrête et remet tes réglages d'export.

## Cleanvoice

Colle ta clé API dans l'écran de fin. Elle reste dans le trousseau du Mac. Ta voix est envoyée à Cleanvoice seulement avec « Nettoyer et poser ». Un son déjà envoyé n'est pas facturé une deuxième fois.

## Fichiers

`~/Movies/VO/<projet>/<date>/` : toutes les prises (`prise-001.wav`…), l'aperçu, le son assemblé et le son nettoyé. L'app n'efface jamais une prise. Resolve lit la VO depuis ce dossier : ne le supprime pas tant que le montage l'utilise.

## Désinstaller

Supprime `~/Applications/VO.app` et `~/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts/Utility/VO.lua`. La clé se retire avec « Changer de clé ».

## Tester

```bash
swift test && python3 -m unittest discover bridge
```
