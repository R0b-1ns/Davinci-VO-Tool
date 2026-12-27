# App VO : design

Statut : à valider. Marques : **[Toi]** = décidé par l'utilisateur, **[Moi]** = proposition de Claude, à corriger si besoin.

## Pourquoi

Enregistrer la voix off de ses vidéos en voyant l'image, pour garder le thème en tête et un ton plus spontané **[Toi]**. Le prompteur de Resolve existe, mais n'utilise pas le micro branché **[Toi]** et ne se branche pas à Cleanvoice.

## Objectifs

- Récupérer la timeline ouverte dans Resolve, importer un texte, enregistrer, déposer la VO sur la timeline **[Toi]**.
- Traiter le son avec Cleanvoice **[Toi]**.
- Choisir son micro par son nom et voir qu'il capte avant de parler **[Moi]**.

## Hors périmètre (v1) **[Moi]**

Défilement automatique, suivi de la voix, génération de voix, montage audio dans l'app, Windows, distribution à d'autres personnes.

## Ce qui en ferait un échec **[Moi]**

- Perdre une prise.
- Modifier ou écraser quelque chose dans le montage existant.
- Une VO décalée par rapport à l'image.
- Un enregistrement muet découvert à la fin.

## Approches

| Approche | Compromis | Décision |
|---|---|---|
| App Mac lancée depuis le menu de Resolve | Accès direct au micro ; fenêtre séparée | **Retenue [Toi]** |
| Plugin intégré (Electron) | Dans le menu des plugins, mais le moteur n'a pas l'autorisation audio : micro probablement bloqué | Écartée |
| Prompteur de Resolve + script Cleanvoice | Le moins de code, mais garde le prompteur et le choix de micro actuels | Écartée |

Avancée du texte : bloc par bloc, à la barre d'espace **[Toi]**. Écartés pour la v1 : défilement calé sur la vidéo (on court après le texte), suivi de la voix (se perd quand on improvise).

## Parcours

1. Dans Resolve : `Workspace > Scripts > VO`. L'app s'ouvre.
2. L'app exporte un aperçu léger de la timeline, entre In et Out s'ils sont posés, sinon en entier.
3. Coller le texte ou importer un `.txt`. Une ligne vide sépare deux blocs.
4. Choisir le micro. Le niveau bouge en direct.
5. **REC** : décompte de 3 s, la vidéo démarre, l'enregistrement aussi.
6. **Espace** : bloc suivant. La vidéo continue.
7. **R** : reprendre le bloc en cours. **Échap** : arrêter.
8. Réécouter, refaire un bloc si besoin.
9. **Nettoyer et poser la VO**.

```
┌───────────────────────────────────────┐
│               TA VIDÉO                │
│      phrase en cours, en grand        │
│      phrase suivante, en gris         │
├───────────────────────────────────────┤
│ Micro : RØDE ▮▮▮▮▯▯     ● REC   ↺     │
│ Bloc 3/12  [Nettoyer et poser la VO]  │
└───────────────────────────────────────┘
```

## Comportements précis **[Moi]**

**Enregistrement.** Le son est enregistré en continu et écrit sur le disque au fur et à mesure (WAV, mono, 48 kHz, 24 bits). Espace pose seulement un repère : aucun mot n'est coupé ni perdu entre deux blocs.

**Position d'un bloc.** Un bloc commence à l'endroit de la vidéo où il a été dit. Le premier commence au départ de l'enregistrement.

**Reprise.** La vidéo revient au début du bloc, avec 2 s d'élan. Pour le bloc en cours, Espace enchaîne sur la suite. Pour un ancien bloc refait après coup, Espace arrête. Les anciennes prises restent sur le disque ; la dernière est utilisée.

**Reprendre après un arrêt.** Après Échap, un micro débranché ou une réouverture, REC repart du bloc en cours, avec 2 s d'élan. Cliquer un autre bloc permet de partir de celui-là. Une session est donc faite de plusieurs enregistrements. Une prise ne remplace que les blocs réellement redits : un bloc interrompu par Échap ne remplace jamais une prise complète.

**Vidéo finie avant le texte.** L'enregistrement continue sur la dernière image jusqu'à Échap : l'app ne coupe jamais la parole. Les blocs qui dépassent sont signalés et posés à la suite, quitte à dépasser le point Out ou la fin du montage.

**Bloc refait trop long.** S'il déborde sur le suivant, l'app le signale. À la pose, il va sur une seconde piste VO : rien n'est écrasé.

**Micro.** L'app retient l'identifiant du micro, pas son numéro. Si le micro retenu est absent, elle le dit et n'en prend pas un autre toute seule. S'il est débranché en cours de prise, elle s'arrête, garde ce qui est enregistré et prévient. Aucun signal pendant 3 s au début d'une prise : alerte visible.

**Son de la vidéo.** Une case pour l'entendre ou non pendant la prise. Coupé par défaut, car sur haut-parleurs il serait repris par le micro.

**Cleanvoice.** Un seul fichier est envoyé : les prises retenues bout à bout, séparées par 0,5 s de silence. Chaque fichier étant facturé au moins une minute, un envoi par bloc coûterait plus cher. Réglages : bruit, « euh », bruits de bouche, volume normalisé, sortie WAV, et mode muet pour garder la durée. Avant l'envoi, l'app affiche la durée qui sera facturée.

**Contrôle de durée.** Si le fichier rendu diffère de plus d'une image, l'app ne le pose pas : elle le signale et propose de poser le son brut.

**Pose.** Le fichier nettoyé est importé dans le Media Pool, puis chaque bloc est posé comme un clip séparé à sa position, sur une **nouvelle** piste « VO ». L'app vérifie que la timeline ouverte est celle de l'export et que sa durée et sa cadence n'ont pas changé. Sinon, elle prévient et laisse choisir : réexporter l'aperçu et refaire les blocs concernés, ou poser quand même aux positions d'origine. Les prises sont gardées dans les deux cas.

**Poser une deuxième fois.** La nouvelle version va sur une nouvelle piste « VO », et l'app désactive la piste VO qu'elle avait créée avant, pour ne pas entendre deux voix. Elle ne la supprime pas et ne touche à aucune autre piste. Si un bloc a changé, tout le fichier repasse par Cleanvoice pour garder un son homogène, avec la durée facturée affichée avant.

**Fichiers.** `~/Movies/VO/<projet>/<date>/` : prises brutes, fichier nettoyé, repères. L'app ne supprime jamais les prises. Fermer puis rouvrir l'app retrouve la dernière session.

**Clé Cleanvoice.** Saisie par l'utilisateur, stockée dans le trousseau macOS, jamais écrite dans un fichier ou un journal.

## Quand ça se passe mal **[Moi]**

| Cas | Réaction |
|---|---|
| Resolve fermé ou aucune timeline | Message clair, bouton Réessayer |
| Export de l'aperçu raté | Message de Resolve, bouton Réessayer |
| Micro refusé par macOS | Explication et lien vers le bon réglage |
| Cleanvoice en échec, sans crédits ou hors ligne | Prises gardées ; Réessayer ou Poser le son brut |
| Pose ratée | Fichier nettoyé gardé ; Réessayer sans repayer Cleanvoice |

## Construction **[Moi]**

- **App :** Swift et SwiftUI, sans dépendance externe. AVFoundation pour la vidéo et le micro. Signée localement.
- **Lien avec Resolve :** un petit script Python lancé par l'app avec le Python fourni par Resolve 21.1. Trois commandes : `info`, `export`, `place`. Réponses en JSON.
- **Entrée de menu :** un script dans le dossier `Scripts/Utility` de l'utilisateur, qui ouvre l'app.
- **Cleanvoice :** API REST v2. `POST /upload`, `PUT` du fichier, `POST /edits`, puis suivi de `GET /edits/{id}`, premier contrôle après 30 s puis toutes les 10 s.

### Faits vérifiés

- Resolve Studio 21.1, macOS 27.0.1, Xcode 27.3 sont installés.
- L'API de Resolve permet de choisir la piste, la position et la portion d'un clip à poser (`AppendToTimeline`), et d'exporter entre deux images.
- Aucune commande de lecture n'a été trouvée dans l'API : d'où l'aperçu exporté.

### À tester en premier, avant de construire le reste

1. Capter le RØDE depuis une app signée localement, lancée depuis le menu de Resolve.
2. Exporter l'aperçu, puis remettre les réglages d'export de l'utilisateur comme avant.
3. Mesurer le décalage entre image et voix, et le compenser. Cible : une image au plus.
4. Vérifier que Cleanvoice rend la même durée en mode muet. La documentation l'annonce sans le garantir. Ce test utilise des crédits et demande la clé de l'utilisateur. Sans clé, le reste avance quand même avec la pose du son brut.

Les tests 2 et 3 se font dans un projet Resolve de test, jamais dans un vrai montage.

## Tests

Tests automatiques sur ce qui peut casser en silence : découpe du texte, repères et reprises, débordements, conversion temps/images (dont 23,976 et 29,97), contrôle de durée, reprise après échec. Puis un essai complet dans le projet de test.

## Laissé au constructeur

Mise en page fine, taille du texte, organisation du code, format du fichier de repères.
