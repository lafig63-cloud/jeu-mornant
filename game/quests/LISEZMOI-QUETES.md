# Écrire des quêtes et des personnages

Tout se fait dans deux fichiers texte de ce dossier, **sans toucher au code** :

- `pnj.json` : les personnages (nom, couleurs, position, répliques) ;
- `quetes.json` : les quêtes (suite d'étapes).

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

L'objectif en cours est indiqué par une **balise jaune** dans le monde et un **point jaune**
sur la mini-carte et la grande carte (Tab).

### Désigner un lieu réel (`target`)

Les 714 lieux de la carte (commerces, mairies, écoles, médecins…) sont dans
`game/data/world/pois.json`. Trois façons de les désigner :

- `"name:Mairie de Mornant"` : par son nom exact (majuscules ignorées) ;
- `"category:boulangerie"` : **le plus proche du joueur** dans cette catégorie ;
- `"id:mairie_de_mornant_4bcc"` : par son identifiant exact.

Catégories : `mairie, boulangerie, pharmacie, boucherie, supermarche, restaurant, bar, tabac,
poste, banque, eglise, ecole, sante, coiffeur, garage, station, gendarmerie, bibliotheque,
patrimoine, hebergement, sport, parc, commerce, service`.

Si un lieu manque ou porte un nom faux, c'est qu'il est ainsi dans OpenStreetMap / Overture :
on peut le corriger sur openstreetmap.org puis régénérer la carte.

---

## 3. Trouver des coordonnées

Le repère du jeu est en mètres : **x vers l'est, z vers le sud** (z négatif = nord), avec
l'origine au centre de Mornant. Le plus simple : ouvrez `pois.json`, cherchez un lieu proche
et reprenez son `pos` (les valeurs sont `[x, altitude, z]` ; gardez la 1re et la 3e).

## 4. Remettre la progression à zéro

La progression est sauvegardée automatiquement. Pour recommencer depuis le début, supprimez le
fichier `sauvegarde_quetes.json` : dans Godot, menu **Projet > Ouvrir le dossier de données
utilisateur**.

## 5. Pour aller plus loin (code)

- `scripts/game.gd` (singleton `Game`) : accès au joueur, aux lieux (`Game.find_poi`),
  aux PNJ (`Game.npcs`) et signaux `poi_interacted`, `dialogue_finished`, `player_entered_zone`.
- `scripts/quests/quest_manager.gd` (singleton `Quests`) : avancement, sauvegarde.
  Pour un nouveau type d'étape, ajoutez un cas dans `_process` ou un signal.
- `scripts/main.gd` : la touche E (`_interact`), la balise, l'apparition des PNJ.
