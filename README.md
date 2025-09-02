# db_scripts — Export / Import MariaDB (MySQL)

Scripts Bash pour **exporter** et **importer** vos bases MariaDB/MySQL entre deux machines (maison ↔ boulot) de manière **fiable**, **reproductible**, et **sécurisée**.

> 🎯 Cible : MariaDB / MySQL  
> 📁 Dossier recommandé : `~/db_scripts/`  
> 📦 Exports : `~/db_scripts/exports/`  
> 🗃️ Sauvegardes avant écrasement : `~/db_scripts/old_database/`  
> 🐚 Shell requis : **bash** (pas `sh` / `dash`)

---

## 1) Arborescence

```
db_scripts/
├─ .env                  # configuration (hôte, port, utilisateur, options mysqldump…)
├─ export_db.sh          # export (mode CLI ou interactif)
├─ import_db.sh          # import (mode CLI ou interactif)
├─ exports/              # dumps générés par l’export
└─ old_database/         # sauvegardes des bases AVANT import (bases “touchées” seulement)
```

---

## 2) Pré‑requis

- **bash** (exécuter avec `./script.sh` ou `bash script.sh`)
- Outils installés dans le PATH :
  - `mysql`, `mysqldump`
  - `gzip` (pour `.gz`) et/ou `zip` (si vous utilisez l’option `.zip`)
  - `tar`, `unzip` (pour `.tar.gz` / `.zip`)
- Accès au serveur MariaDB/MySQL.

Sous Ubuntu/Debian :
```bash
sudo apt update
sudo apt install mariadb-client zip unzip
```

Rendre les scripts exécutables :
```bash
cd ~/db_scripts
chmod +x export_db.sh import_db.sh
```

---

## 3) Configuration (`.env`)

Créez `~/db_scripts/.env` : *(si `DB_PASSWORD` est vide, le client demandera le mot de passe au moment de l’exécution)*

```dotenv
# Connexion MariaDB/MySQL
DB_HOST=127.0.0.1
DB_PORT=3306
DB_USER=root
DB_PASSWORD=

# Options mysqldump (ajustez selon vos besoins)
DUMP_OPTIONS="--single-transaction --routines --triggers --events --hex-blob"

# Bases à ignorer lors de --all
IGNORE_DATABASES="mysql information_schema performance_schema sys"
```

> 💡 Pour les très grosses bases, ajoutez `--quick` à `DUMP_OPTIONS`.

---

## 4) Export (`export_db.sh`)

### 4.1 Mode **interactif** (aucun argument)
```bash
cd ~/db_scripts
./export_db.sh
```
- Le script **liste vos bases** (hors systèmes).
- Vous **saisissez le nom** de la base à exporter.
- Il vous demande si vous voulez **compresser** : `gz` / `zip` / `none`.
- Le fichier est créé dans `exports/` avec le nom :  
  `NOMDB__YYYYmmdd-HHMMSS__NOMPC.sql(.gz|.zip)`

### 4.2 Mode **CLI**
- **Toutes les bases** (hors systèmes), compressées en `.gz` :
  ```bash
  ./export_db.sh --all -gz
  ```
- **Bases sélectionnées** en `.zip`, avec un nom de PC explicite :
  ```bash
  ./export_db.sh akhademie ragos_v1 --pc HOMEPC -zip
  ```

**Options disponibles**
- `--all` : exporter toutes les bases (hors systèmes)
- `--pc NOM` : nom de machine dans le nom de fichier (défaut : `hostname`)
- `-gz` : compresser en `.gz` *(le `.sql` est supprimé)*
- `-zip` : compresser en `.zip` *(le `.sql` est supprimé)*

---

## 5) Import (`import_db.sh`)

### 5.1 Mode **interactif** (aucun argument)
```bash
cd ~/db_scripts
./import_db.sh
```
- Le script **liste** les dumps disponibles dans `exports/` (`*.sql`, `*.sql.gz`, `*.tar.gz`, `*.zip`).
- Vous **choisissez** un numéro dans un menu.
- Si le dump **ne contient pas** `CREATE DATABASE`/`USE`, le script **demande la base cible**.
- **Avant d’écraser**, il **sauvegarde uniquement** les **bases “touchées”** par l’import dans `old_database/`, puis : `DROP` → `CREATE` → **import**.

### 5.2 Mode **CLI**
- Importer un dump **unique** dans la base `ragos_v1` (avec nom de PC “BUREAU”) :
  ```bash
  ./import_db.sh exports/ragos_v1__2025-09-02-215143__HOMEPC.sql.gz --db ragos_v1 --pc BUREAU
  ```
- Importer une **archive** contenant plusieurs SQL (le script détecte les bases ciblées et ne sauvegarde **que celles‑là**) :
  ```bash
  ./import_db.sh exports/all_2025-09-02.tar.gz --pc BUREAU
  ```

**Sauvegardes générées**
```
old_database/NOMDB__YYYYmmdd-HHMMSS__NOMPC.sql.gz
```

---

## 6) Workflow conseillé (maison ↔ boulot)

1) **À la maison** (machine A) — exporter la base souhaitée :
```bash
cd ~/db_scripts
./export_db.sh ragos_v1 -gz
# → exports/ragos_v1__2025-09-02-215143__baraka-huawei.sql.gz
```

2) **Transférer** vers la machine B (boulot) :
```bash
# depuis la machine A
scp ~/db_scripts/exports/ragos_v1__*.sql.gz bob@machineB:~/db_scripts/exports/
# ou (reprend si interrompu)
rsync -avP ~/db_scripts/exports/ragos_v1__*.sql.gz bob@machineB:~/db_scripts/exports/
```

3) **Au boulot** (machine B) — importer :
```bash
cd ~/db_scripts
./import_db.sh ragos_v1__2025-09-02-215143__baraka-huawei.sql.gz --db ragos_v1 --pc BUREAU
```

---

## 7) Bonnes pratiques & sécurité

- ❌ **Ne synchronisez pas** `exports/` ou `old_database/` avec un outil de sync temps réel (risque de fichiers partiels/verrouillages).
- ✅ Utilisez **Git** pour le code, **dump/restore** pour les données.
- ✅ Gardez `exports/`, `old_database/` et `.env` **hors Git** (ajoutez un `.gitignore`) :
  ```gitignore
  exports/
  old_database/
  .env
  ```
- ✅ Fermez les connexions actives à la DB avant import (évite les verrous).
- 🔐 Les dumps contiennent des données : protégez‑les, chiffrez si nécessaire.

---

## 8) Dépannage (FAQ)

**Le menu s’affiche mal / “Fichier introuvable” après la sélection**  
→ Assurez‑vous d’exécuter avec **bash** : `./import_db.sh` ou `bash import_db.sh` (pas `sh`).  
Le menu est géré via `select` et les sorties `stderr/stdout` ont été corrigées.

**On me demande le mot de passe alors que `DB_PASSWORD` est vide**  
→ C’est volontaire. Soit vous renseignez `DB_PASSWORD` dans `.env`, soit vous laissez le prompt.

**`mysqldump` introuvable**  
→ Installez le client MariaDB/MySQL (ex. `sudo apt install mariadb-client`).

**Import multi‑DB**  
→ Le script scanne `CREATE DATABASE` / `USE` pour déterminer les bases **touchées** et ne sauvegarde **que celles‑là**.

---

## 9) Références rapides

### Export
```bash
./export_db.sh                 # interactif
./export_db.sh --all -gz       # toutes les DB en .gz
./export_db.sh db1 db2 -zip    # bases choisies en .zip
```

### Import
```bash
./import_db.sh                 # interactif (liste exports/)
./import_db.sh exports/xxx.sql.gz --db ma_base --pc BUREAU
```

---

## 10) Notes techniques (comportements clés)

- **Export**
  - Crée `exports/` automatiquement.
  - Si `-gz`/`-zip` → **ne garde que le compressé**.
  - Nom : `DB__DATE-HEURE__PC.sql(.gz|.zip)`.
  - `--all` ignore les bases systèmes via `IGNORE_DATABASES`.

- **Import**
  - Mode interactif : menu `select` sur `exports/`.
  - Accepte `*.sql`, `*.sql.gz`, `*.tar.gz`, `*.zip`; décompression auto dans un **tmp**.
  - Détecte les **DB à toucher** (ou `--db NOM`) et **ne sauvegarde que celles‑là**.
  - `DROP DATABASE` → `CREATE DATABASE utf8mb4` → import.
  - À la fin, compresse tout `.sql` restant dans `old_database/`.

---

**Auteur** : Scripts personnalisés pour votre workflow (maison ↔ boulot).  
Besoin d’une version **cron** pour exports auto avec rotation (7/14/30 jours) ? Dites‑le et on l’ajoute.
