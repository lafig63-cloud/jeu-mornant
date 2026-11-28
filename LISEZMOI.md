# Mornant – prototype de jeu en monde ouvert

Un prototype de jeu à la GTA sur la **vraie carte de Mornant** (Rhône) : tracé réel des routes,
emprise réelle des bâtiments, relief réel, rivières, forêts et champs. Vous pouvez marcher,
monter dans une voiture et rouler dans toute la commune. Les graphismes sont stylisés ;
c'est la carte qui est fidèle.

Le projet est prévu pour accueillir ensuite **Chabanière, Beauvallon et Givors** : toutes les
villes partagent le même repère de coordonnées, il suffit de relancer le générateur avec leurs noms.

---

## 1. Jouer (5 minutes)

### Installer Godot (gratuit)

1. Allez sur **https://godotengine.org/download** .
2. Téléchargez **Godot Engine 4** dans la version « standard » (pas la version « .NET »).
   Il faut la version **4.4 ou plus récente**.
3. Godot ne s'installe pas : c'est un simple programme. Décompressez le fichier `.zip`
   et lancez `Godot_v4.x-stable_win64.exe` (Windows) ou l'application Godot (Mac).

### Le plus simple : le lanceur

Double-cliquez sur **`Lancer-Mornant.bat`** (à la racine du dossier). Il :
1. télécharge la dernière version du jeu s'il y en a une (aucune réinstallation à faire) ;
2. trouve Godot (dans le sous-dossier `godot\` ou dans vos Téléchargements) ;
3. prépare les nouveaux fichiers et lance le jeu.

Vos sauvegardes et réglages ne sont jamais effacés par une mise à jour.

### Ouvrir le projet dans l'éditeur (pour modifier le jeu)

1. Dans la fenêtre de démarrage de Godot, cliquez sur **Importer**.
2. Choisissez le fichier `game/project.godot` de ce dossier, puis **Importer et modifier**.
3. La première ouverture prend moins d'une minute : Godot ne prépare plus que quelques images.
   Les tuiles de la carte (dossier `data/world/chunks/`) sont lues pendant la partie.
   **Dézippez dans un nouveau dossier** plutôt que par-dessus l'ancienne version.
4. Appuyez sur **F5** (ou le bouton ▶ en haut à droite) pour lancer le jeu.

### Commandes

| Action | Clavier (AZERTY ou QWERTY) | Manette |
|---|---|---|
| Se déplacer / conduire | Z Q S D ou flèches | (manette désactivée pour l'instant) |
| Caméra | souris (molette = zoom) | stick droit |
| Courir | Maj | clic stick gauche |
| Sauter / frein à main | Espace | A |
| Parler à un habitant, entrer / acheter dans un lieu, monter / descendre, voler un véhicule | E ou F | Y |
| Discussion : passer une réplique / choisir (accepter, refuser, acheter) | E ou Espace / 1, 2 | |
| Coup de poing | clic gauche ou C | |
| Manger (pain, repas, courses...) | G | |
| Remettre la voiture sur ses roues | R | Select |
| Grande carte (molette = zoom, clic-glisser = déplacer, Espace = recentrer) | Tab | X |
| Aide à l'écran | F1 | |
| Pause et crédits | Échap | Start |

### Le monde vivant

- Des milliers d'habitants fictifs vivent dans les vraies maisons : chacun a un nom, un âge,
  un métier, un caractère et un emploi du temps (travail, courses, bar le soir, messe le dimanche).
- L'horloge du jeu tourne (1 minute du jeu = 2 secondes) : en haut à droite, l'heure et votre argent.
  La nuit, les fenêtres et les lampadaires s'allument.
- Parlez à un habitant (E) : la caméra passe en plans de cinéma (bandes noires, sous-titres).
  Chaque discussion apporte quelque chose : un vrai lieu utile du coin (marqué sur la carte),
  un conseil, une anecdote sur la commune, une rumeur... ou une **quête secondaire** payée
  (faire une course, déposer un colis à la poste, porter une lettre, retrouver un objet perdu).
  Les habitants viennent parfois vous aborder eux-mêmes. Ils se souviennent de vous.
- Devant un commerce (boulangerie, tabac, pharmacie, bar...), touche E pour acheter.
- Voitures, motos et bus roulent en respectant (presque tous) le code de la route.
  Chaque véhicule a une gamme de 1 à 5 étoiles : plus c'est rare, plus c'est rapide.
- Pour tout recommencer à zéro : supprimez le fichier `monde.json` (voir game/quests/LISEZMOI-QUETES.md).

### Survie

- Sous la mini-carte : **vie** (vert), **endurance** (bleu) et **faim** (orange).
- Courir vide l'endurance. Plus vous courez souvent, plus elle augmente (jusqu'au double).
  À la **salle de sport** (lieu « Sport », touche E devant), une séance coûte 8 € et augmente
  l'endurance et la force des coups.
- La faim baisse avec le temps : achetez à manger (baguette, repas au restaurant...) puis touche **G**.
  À zéro, vous perdez de la vie.
- Chutes, accidents, voitures et bagarres font perdre de la vie. À zéro : vous vous réveillez à
  l'hôpital (ou à la pharmacie la plus proche), avec des frais médicaux.
- Frapper ou tuer un habitant a des conséquences : il peut riposter ou fuir, sa famille vous en veut,
  et si un témoin ou un gendarme vous voit, vous êtes **recherché** (étoiles en haut à droite).
  Les gendarmes vous poursuivent ; s'ils vous attrapent, c'est l'amende. Cachez-vous un moment
  pour qu'ils perdent votre trace.
- La mini-carte tourne avec la caméra ; les lieux proches portent une lettre, expliquée à droite.

### Mettre à jour la carte avec les données officielles (OpenStreetMap + IGN)

Sur la page GitHub du dépôt : onglet **Actions** > **Générer la carte** > **Run workflow**.
GitHub télécharge OpenStreetMap (routes, sens uniques, bâtiments, commerces, parcs, places, lacs)
et l'IGN (hauteur des bâtiments, relief), refait la carte (environ 10 minutes) et la publie :
il suffit ensuite de relancer **Lancer-Mornant.bat**.

### Si le jeu est lent

- **F2** change la qualité graphique : Sans échec, Basse (par défaut), Moyenne, Haute.
  Le choix est gardé pour la prochaine fois.
- Si le jeu a été coupé pendant le chargement (gel, plantage), il redémarre tout seul
  en mode **Sans échec**.
- Le jeu est limité à 60 images par seconde (30 en Sans échec) pour ne pas faire chauffer la machine.

Les touches sont lues selon leur **position** sur le clavier : en AZERTY, c'est bien Z Q S D.

À l'écran : la commune et la rue où vous êtes (noms réels), l'objectif de quête en jaune,
la vitesse en km/h, une mini-carte en bas à gauche avec les commerces et services (points de couleur)
et l'objectif (point jaune). Une balise jaune montre l'objectif dans le monde.

### Nouveautés de la version 2 (carte réaliste)

- **Routes** : vrais carrefours (plus de routes qui se chevauchent), passages piétons en ville,
  lignes au sol, trottoirs avec bordures, ponts avec garde-corps, routes de campagne sans trottoir.
- **Rivières** : le lit descend toujours vers l'aval, l'eau passe sous les routes (buses)
  au lieu de les inonder, berges en pente, piscines encastrées dans les jardins.
- **Entre les routes** : chaque maison a sa parcelle (jardin, haie, muret, clôture, portail
  et allée), zones industrielles grillagées, vignes en rangs, parcs, arbres d'alignement.
- **Façades** : fenêtres, portes et volets répartis selon la largeur des murs, vitrines au
  rez-de-chaussée quand un commerce réel est là, murs aveugles entre maisons mitoyennes,
  toits à 2 ou 4 pans même sur les formes en L, cheminées, toits plats avec acrotère.
- **Mobilier** : lampadaires, poteaux, stops, bancs, arbustes (solides : on ne passe plus au travers).
- **Prêt pour l'histoire** : 714 lieux réels utilisables dans les quêtes, des PNJ avec dialogues,
  une quête d'exemple. Tout se règle dans des fichiers texte : voir
  **`game/quests/LISEZMOI-QUETES.md`**.

---

## 2. Comment c'est fait

```
jeu-mornant/
├── LISEZMOI.md            ce fichier
├── LICENCES-DONNEES.md    licences et crédits des données (à garder avec le jeu)
├── pipeline/              le générateur de carte (Python)
│   ├── build_world.py     script principal
│   ├── config.json        villes, origine du monde, résolutions
│   └── mapgen/            modules : sources de données, relief, routes, bâtiments...
└── game/                  le projet Godot
    ├── project.godot
    ├── scenes/main.tscn   scène principale (noeuds Actors = joueur et voitures, PNJ)
    ├── quests/            VOS quêtes et personnages (pnj.json, quetes.json, guide)
    ├── scripts/           code du jeu (GDScript)
    │   ├── game.gd            singleton Game : joueur, lieux, PNJ, signaux d'interaction
    │   ├── main.gd            démarrage, touche E, balise de quête
    │   ├── world/             chargement des tuiles de carte, mobilier, noms de rues
    │   ├── actors/            joueur, voiture, PNJ, caméra
    │   ├── quests/            gestionnaire de quêtes (singleton Quests)
    │   └── ui/                interface, mini-carte
    ├── shaders/           apparence du sol, des routes, des façades, de l'eau
    └── data/world/        la carte générée (tuiles .glb, mobilier .bin, lieux pois.json, mini-carte...)
```

**Pourquoi Godot ?** Gratuit, libre (licence MIT), sans redevance même si vous vendez le jeu,
léger (moins de 200 Mo), et son langage GDScript est simple à apprendre. Unreal est très puissant mais
lourd et prend 5 % au-delà d'un million de dollars de revenus ; Unity a changé ses conditions
plusieurs fois. Pour un projet qui démarre de zéro, Godot est le plus efficace.

**D'où vient la carte ?**

| Élément | Source | Précision |
|---|---|---|
| Routes, noms de rues, bâtiments, rivières, forêts, champs | OpenStreetMap | au mètre près en ville |
| Relief | IGN RGE ALTI (1 à 5 m), sinon AWS Terrain Tiles | voir plus bas |
| Hauteur réelle, matériaux des murs et des toits, pente des toits | IGN BD TOPO (quand le générateur tourne sur votre PC) | mesurés par l'IGN |
| Hauteur des bâtiments | OpenStreetMap quand elle est renseignée, sinon estimée | ~20 % mesurées |
| Commerces et services (lieux des quêtes) | OpenStreetMap / Overture Places | nom et position réels |
| Jardins, clôtures, mobilier | déduits de la carte (règles automatiques) | plausibles, pas relevés |

Le générateur :
1. télécharge les données de la zone (commune + 250 m de marge) ;
2. construit une grille de relief tous les 5 m, aplanit la chaussée sous chaque route
   et creuse le lit des rivières et des plans d'eau ;
3. extrude chaque bâtiment depuis son emprise réelle (toits en tuiles à 2 ou 4 pans pour
   les maisons rectangulaires, toits plats pour les grands bâtiments) ;
4. découpe le monde en tuiles de 500 m (fichiers `.glb`), que le jeu charge et décharge
   autour du joueur. C'est ce qui permettra d'ajouter les autres villes sans ralentir.

### À propos de la version fournie

La carte livrée a été générée depuis un serveur qui n'avait pas accès à l'API OpenStreetMap
ni au service de l'IGN. Elle utilise donc :
- **Overture Maps**, qui redistribue les données OpenStreetMap (même tracé des routes,
  mêmes bâtiments, complétés par quelques emprises détectées par satellite) ;
- **AWS Terrain Tiles** pour le relief, moins précis que l'IGN (environ 10 à 30 m).

En relançant le générateur **sur votre ordinateur**, il utilisera directement OpenStreetMap
et le relief IGN, donc une carte encore plus fidèle (voir ci-dessous).

---

## 3. Régénérer la carte ou ajouter une ville

### Installer Python (une seule fois)

1. Téléchargez Python 3.11 ou plus récent sur **https://www.python.org/downloads/**.
   Sous Windows, cochez **« Add Python to PATH »** pendant l'installation.
2. Ouvrez un terminal (Windows : touche Windows, tapez `cmd`, Entrée) et allez dans le dossier :
   ```
   cd chemin\vers\jeu-mornant\pipeline
   pip install -r requirements.txt
   ```

### Lancer le générateur

```
python build_world.py mornant
```

Comptez 3 à 10 minutes. Les téléchargements sont gardés dans `pipeline/cache/`,
donc les relances suivantes sont plus rapides. Pour forcer des données fraîches, supprimez ce dossier.

Pour générer plusieurs villes ensemble (elles se raccordent automatiquement) :

```
python build_world.py mornant chabaniere beauvallon givors
```

Options utiles :
- `--source overpass` ou `--source overture` : forcer une source de carte ;
- `--dem terrarium` : relief AWS si le service IGN ne répond pas.

Ensuite, rouvrez le projet dans Godot : il réimporte les nouvelles tuiles tout seul.

Le point de départ de chaque ville se règle dans `pipeline/config.json` (`spawn_lonlat`,
longitude puis latitude). Il est ramené automatiquement sur la route la plus proche.

---

## 4. Et après ?

Idées pour les prochaines étapes :
1. Circulation : voitures et piétons qui suivent le vrai réseau routier.
2. Panneaux de noms de rues, feux tricolores, marquages des places de parking.
3. Balcons, enseignes avec le vrai nom des commerces, intérieurs de quelques lieux clés.
4. Ajouter les trois autres villes (Chabanière, Beauvallon, Givors).
5. Cycle jour/nuit, argent, police.
