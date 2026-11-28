# Écrire des quêtes et des personnages

Tout se fait dans des fichiers texte de ce dossier, **sans toucher au code** :

- `pnj.json` : les personnages principaux de l'histoire (nom, couleurs, position, répliques) ;
- `quetes.json` : les quêtes (suite d'étapes) ;
- `vie.json` : les **habitants** du monde (métiers, prénoms, tenues, personnalités, répliques) ;
- `vehicules.json` : les **véhicules** (modèles, gamme, rareté, performances, couleurs).

Ouvrez-les avec n'importe quel éditeur de texte (Bloc-notes, VS Code, ou directement dans Godot).
Attention aux virgules et aux guillemets : le format est du JSON. En cas d'erreur, Godot affiche
« pnj.json illisible » ou « quetes.json illisible » dans la console en bas.

Une quête d'exemple, « Premiers pas à Mornant », est fournie : elle sert de modèle.

---

## 1. Les personnages (`pnj.json`)

```json
{
  "id": "lucas",
  "name": "Lucas",
  "pos": [-24.0, -22.0],
  "colors": {"skin": "#eec29e", "shirt": "#b8452e", "pants": "#3a3f55", "hair": "#3b2414"},
  "dialogue": {
    "default": ["Salut ! Belle journee a Mornant, hein ?"],
    "premiers-pas:0": ["Ah, te voila enfin !", "Commence par la mairie."]
  }
}
```

| Champ | Rôle |
|---|---|
| `id` | identifiant unique, sans espace (utilisé par les quêtes) |
| `name` | nom affiché au-dessus de sa tête et dans la boîte de dialogue |
| `pos` | position `[x, z]` en mètres (voir « Trouver des coordonnées ») |
| `near` + `offset` | au lieu de `pos` : à côté d'un vrai lieu, ex. `"near": "name:Mairie de Mornant", "offset": [3, 2]` |
| `colors` | facultatif : peau, haut, pantalon, cheveux (couleurs `#rrggbb`) |
| `dialogue` | les répliques (une par appui sur E) |

**Répliques selon l'histoire.** La clé `"<id de quête>:<numéro d'étape>"` (étapes numérotées à
partir de 0) est utilisée quand le joueur en est à cette étape ; sinon le PNJ dit `"default"`.
C'est ce qui permet à un personnage central de dire des choses différentes à chaque chapitre.

---

## 2. Les quêtes (`quetes.json`)

```json
{
  "id": "premiers-pas",
  "title": "Premiers pas a Mornant",
  "auto_start": true,
  "steps": [
    {"type": "talk", "npc": "lucas", "text": "Parler a Lucas"},
    {"type": "visit", "target": "name:Mairie de Mornant", "radius": 10, "text": "Aller a la {lieu}"},
    {"type": "interact", "target": "category:boulangerie", "text": "Acheter du pain : {lieu}"},
    {"type": "drive", "text": "Monter dans une voiture"},
    {"type": "talk", "npc": "lucas", "text": "Revenir voir Lucas"}
  ],
  "reward": {"message": "Quete terminee !"},
  "next": "id-de-la-quete-suivante"
}
```

- `auto_start` : la quête démarre toute seule au lancement (une seule à la fois).
- `next` : facultatif, la quête qui s'enchaîne à la fin (pour faire des chapitres).
- `text` : l'objectif affiché en jaune à l'écran ; `{lieu}` est remplacé par le nom du lieu visé.

### Types d'étapes

| Type | Le joueur doit… | Champs |
|---|---|---|
| `talk` | parler à un PNJ (E) jusqu'à la fin de ses répliques | `npc` |
| `visit` | aller à un endroit | `target` ou `pos: [x, z]`, `radius` (mètres, 8 par défaut) |
| `interact` | aller devant un lieu et appuyer sur E | `target` |
| `drive` | monter dans une voiture | – |
| `zone` | entrer dans une zone (pour plus tard, via le code) | `zone` |
| `talk` + rôle | parler à n'importe quel habitant de ce métier | `npc: "role:boulanger"` |
| `social` | faire une action précise avec un habitant | `action`, `role` (facultatif), `min_affinite` (facultatif) |
| `buy` | obtenir un objet (en l'achetant à un commerçant) | `item` (ex. `baguette`, `cafe`, `journal`, `rosette`) |
| `time` | attendre une heure de la journée | `hour` (ex. `20` pour 20 h) |

Actions possibles pour `social` : `saluer`, `discuter`, `complimenter`, `provoquer`, `offrir`,
`service`, `suivre` (l'habitant accepte de te suivre), `voler` (voler sa voiture), `heurter`, `frapper` (coup de poing), `tuer`.
Exemple : `{"type": "social", "action": "complimenter", "role": "pharmacien", "min_affinite": 30,
"text": "Gagner la confiance d'un pharmacien"}`.

Une deuxième quête d'exemple, « Se faire des amis », montre ces nouvelles étapes.

L'objectif en cours est indiqué par une **balise jaune** dans le monde et un **point jaune**
sur la mini-carte et la grande carte (Tab).

### Désigner un lieu réel (`target`)

Les 714 lieux de la carte (commerces, mairies, écoles, médecins…) sont dans
`game/data/world/pois.json`. Trois façons de les désigner :

- `"name:Mairie de Mornant"` : par son nom exact (majuscules ignorées) ;
- `"category:boulangerie"` : **le plus proche du joueur** dans cette catégorie ;
- `"id:mairie_de_mornant_4bcc"` : par son identifiant exact.

Catégories : `mairie, boulangerie, pharmacie, boucherie, supermarche, restaurant, bar, tabac,
poste, banque, eglise, ecole, sante, coiffeur, garage, station, gendarmerie, pompiers,
bibliotheque, patrimoine, hebergement, sport, parc, commerce, service`.

Si un lieu manque ou porte un nom faux, c'est qu'il est ainsi dans OpenStreetMap / Overture :
on peut le corriger sur openstreetmap.org puis régénérer la carte.

---

## 3. Les habitants (`vie.json`)

Environ 4 500 habitants sont créés automatiquement à partir des **vrais logements** de la carte
et des **vrais commerces** : chacun a un nom, un âge, une apparence (sexe, taille, corpulence,
couleur de peau, coiffure, barbe, lunettes, tenue), un **métier** et un lieu de travail, une
**personnalité** (sociable, gentil, colérique, honnête, curieux), un **mode de vie** (lève-tôt,
fêtard, sportif, casanier, pratiquant…), une famille, des amis, des voisins… et des ennemis.

Chacun suit un **emploi du temps** selon l'heure du jeu (1 minute de jeu = 2 secondes) : le
boulanger ouvre à 6 h, les employés partent à Lyon le matin, les retraités vont chercher le pain
et se promènent, les fêtards sortent au bar le soir, les pratiquants vont à la messe le dimanche.
Seuls ceux qui sont **dehors, près de toi** apparaissent en 3D ; les autres continuent leur vie.

Ce qu'on peut modifier dans `vie.json` :

| Partie | Rôle |
|---|---|
| `population` | nombre maximum d'habitants, personnes par maison / immeuble, graine du hasard |
| `metiers` | chaque métier : lieu de travail (`lieu` = catégorie de lieu réel), nombre par lieu, `horaires` (heures décimales : 15.5 = 15 h 30), jours (`semaine`, 0 = lundi), tenue, richesse, âges |
| `prenoms`, `noms` | listes de prénoms (par sexe et génération) et de noms de famille |
| `dialogues` | toutes les répliques ; `{prenom}`, `{metier}`, `{rue}`, `{autre}`… sont remplacés |
| `services` | ce que chaque métier propose (prix, objet donné, réponse) |

**Discuter avec un habitant** : approche-toi et appuie sur **E**. La discussion se joue toute
seule en plans cinématiques (E ou Espace pour passer une réplique) ; les choix (touches **1**, **2**)
n'apparaissent que pour une vraie décision : accepter / refuser une quête, acheter ce que vend un
commerçant à son travail. Le contenu est tiré du monde réel : lieux de pois.json les plus proches
(avec le nom de la rue), quêtes secondaires générées (`course`, `colis`, `lettre`, `perdu`, voir
scripts/life/conversation.gd), rumeurs sur ses proches. Chaque discussion fait évoluer son
**affinité** (sauvegardée). Les quêtes envoient le signal `resident_interacted` avec l'action
`quete_secondaire` quand elles se terminent.

## 4. Les véhicules (`vehicules.json`)

Chaque modèle a une **gamme** (1 = bas de gamme à 5 = exceptionnel), une **rareté** (plus le
nombre est grand, plus on le croise souvent), une vitesse maximale (`vmax`, km/h), une masse,
une force moteur, une adhérence, des dimensions et une liste de couleurs. La `forme` choisit la
silhouette : `scooter`, `moto`, `moto_sport`, `citadine`, `compacte`, `berline`, `break`, `suv`,
`fourgon`, `pickup`, `coupe`, `supercar`, `bus`. Les noms sont inventés (pas de vraies marques).

## 5. Trouver des coordonnées

Le repère du jeu est en mètres : **x vers l'est, z vers le sud** (z négatif = nord), avec
l'origine au centre de Mornant. Le plus simple : ouvrez `pois.json`, cherchez un lieu proche
et reprenez son `pos` (les valeurs sont `[x, altitude, z]` ; gardez la 1re et la 3e).

## 6. Remettre la progression à zéro

La progression est sauvegardée automatiquement. Pour recommencer depuis le début, supprimez le
fichier `sauvegarde_quetes.json` (et `monde.json` pour l'heure, l'argent et la mémoire des
habitants) : dans Godot, menu **Projet > Ouvrir le dossier de données
utilisateur**.

## 7. Pour aller plus loin (code)

- `scripts/game.gd` (singleton `Game`) : accès au joueur, aux lieux (`Game.find_poi`),
  aux PNJ (`Game.npcs`) et signaux `poi_interacted`, `dialogue_finished`, `player_entered_zone`.
- `scripts/quests/quest_manager.gd` (singleton `Quests`) : avancement, sauvegarde.
  Pour un nouveau type d'étape, ajoutez un cas dans `_process` ou un signal.
- `scripts/main.gd` : la touche E (`_interact`), la balise, l'apparition des PNJ, jour / nuit.
- `scripts/life/life.gd` (singleton `Life`) : horloge, habitants, emplois du temps, mémoire,
  signal `resident_interacted(rid, action, info)` pour les quêtes.
- `scripts/life/pedestrians.gd`, `pedestrian.gd` : habitants affichés, rencontres entre eux.
- `scripts/vehicles/traffic.gd` : circulation et code de la route ; `vehicle_model.gd` : formes 3D.
