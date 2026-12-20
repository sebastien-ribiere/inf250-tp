# CORRIGÉ FORMATEUR — TP A Nereide (ne pas distribuer)

Jeu de données : seed `20261209`, fenêtre 2026-12-09 08:00–12:00 UTC, 186 événements (21 AUT, 33 API, 63 DAT, 69 NET).
Les identifiants ci-dessous sont ceux de `student/data/*.csv`. `ground_truth.json` liste les événements clés par catégorie ;
`tools/verify.py` contrôle que chacun d'eux est cité ici.

## 1. Ce qui s'est réellement passé (récit de référence)

La clé d'accès statique `ak-fict-batch-01`, propre au traitement batch (`svc-order-batch`), est présentée depuis
`203.0.113.77` (Internet, client `python-requests/2.31.0`) alors que le batch s'exécute toujours depuis `198.51.100.70`
(client `nereide-batch/3.4`). L'acteur énumère la configuration et le stockage, lit deux références de secrets,
tente sans succès de créer une clé et d'attacher une politique (IAM refusé), puis télécharge par le point d'accès
stockage 18 objets journalisés (bucket clients et archive de commandes), plus un volume non journalisé pendant un trou
de journalisation. Il revient à 11:18 avec la même clé : elle n'a pas été révoquée.

**Cause racine (fiction, révélée au formateur uniquement)** : politique effective de `svc-order-batch` = lecture de
`config/prod/*` et de `bkt-*` (jokers) au lieu de `config/prod/batch/*` et `bkt-orders-synth/incoming/*` ; clé statique sans
restriction d'origine ni rotation ; point d'accès stockage et passerelle d'API joignables depuis Internet ; sn-app → Internet
non filtré (non exploité dans les journaux). Les actions IAM sont, elles, correctement refusées : les droits sont
excessifs en lecture, pas en administration. **Vecteur initial de compromission de la clé : inconnu** (aucun journal d'hôte).

## 2. Chronologie attendue (UTC)

| Heure | Acteur | Événement | IDs | Cat. | Confiance |
|---|---|---|---|---|---|
| 08:00–11:30, toutes les 30 min | `svc-order-batch` depuis `198.51.100.70` | exécutions nominales du batch (jeton, config `batch/schedule`, lecture `incoming/`, écriture `processed/`) | AUT-0002, AUT-0007, AUT-0010, AUT-0012, AUT-0015, AUT-0017, AUT-0018, AUT-0021 | N | élevée |
| 08:10:12–08:12:03 | `a.martin` via bastion | 3 échecs `bad_password` puis succès avec MFA | AUT-0003, AUT-0004, AUT-0005, AUT-0006 | B | élevée |
| 08:21:03 | `a.martin` | lecture `config/prod/orders/db-conn-ref` sous `CHG-2026-1209-03` | API-0005 | N | élevée |
| 09:00:26–09:08 | scanner `192.0.2.50` | scan planifié (SEC-2026-W50), nombreux `deny` | NET-0014, NET-0015, NET-0016, NET-0017, NET-0019, NET-0020, NET-0021, NET-0023, NET-0025, NET-0026 | B | élevée |
| 09:05:14 | `a.martin` | écriture `feature-flags` sous `CHG-2026-1209-03` | API-0011 | N | élevée |
| 09:15:05–09:15:20 | `svc-reporting` | lecture de deux parts du bucket clients (attendu) | DAT-0017, DAT-0019 | N | élevée |
| 09:41:48 | `203.0.113.77` | échec sur identité inexistante `svc-order-batch-dev` (sondage) | AUT-0013 | A | moyenne |
| 09:42:10 | `203.0.113.77` | **première utilisation illégitime** de la clé batch ; jeton `tok-1739efa6` | AUT-0014 | A | élevée |
| 09:42:31–09:43:05 | idem | énumération des clés de config, lecture `orders/db-conn-ref` | API-0014, API-0015 | A | élevée |
| 09:43:22 | idem | lecture `payments/api-token-ref` (hors périmètre) | API-0016 | A | élevée |
| 09:43:41 | idem | lecture `batch/schedule` (dans le périmètre, mauvaise origine) | API-0017 | A | élevée |
| 09:44:10–09:45:02 | idem | énumération stockage : buckets, clients, archive | API-0018, API-0019, API-0020 | A | élevée |
| 09:46:15–09:47:40 | idem | tentatives IAM refusées (liste, création de clé, politique) | API-0021, API-0022, API-0023 | A | élevée |
| 09:50:10–09:58:57 | idem | lecture `customers-part-001` à `010` (≈ 102,6 Mo journalisés) | DAT-0026, DAT-0027, DAT-0028, DAT-0030, DAT-0031, DAT-0032, DAT-0033, DAT-0034, DAT-0035, DAT-0036 | A | élevée |
| 09:50–09:59 | flux `203.0.113.77` ← stockage | volumes cohérents avec les lectures | NET-0038, NET-0040, NET-0041, NET-0042 | A | élevée |
| 10:01:20–10:09:00 | idem | **trou de journalisation** : 3 flux sortants ≈ 245,4 Mo sans événement d'accès | DAT-0040 (marqueur), NET-0046, NET-0047, NET-0049 | A / ? | élevée (flux) / nulle (contenu) |
| 10:10:18–10:15:21 | idem | lecture parts `011`–`014` (clients) et 4 parts d'archive de commandes (≈ 59,6 Mo) | DAT-0041, DAT-0042, DAT-0043, DAT-0044, DAT-0045, DAT-0047, DAT-0048, DAT-0049 | A | élevée |
| 10:10–10:16 | flux `203.0.113.77` ← stockage | volumes cohérents | NET-0050, NET-0051 | A | élevée |
| 10:17:30 | idem | liste de `bkt-exports-tmp` (repérage d'une zone de dépôt ?) | API-0026 | A | moyenne |
| 11:18:55–11:20:04 | idem | retour avec la même clé (nouveau jeton `tok-b4955e33`), liste du bucket clients, relecture de `payments/api-token-ref` | AUT-0020, API-0031, API-0032 | A | élevée |

Flux du plan de contrôle de l'acteur : NET-0034, NET-0035, NET-0036, NET-0052, NET-0063.

Le batch légitime continue pendant l'incident (09:30, 10:00, 10:30…) : un même `identity` a des jetons simultanés,
distinguables par `source_ip`, `user_agent` et `token_id`. Ne pas conclure « l'hôte batch est compromis » : rien ne le montre.

## 3. Constats attendus

| # | Constat | Preuves | Statut |
|---|---|---|---|
| C1 | La clé `ak-fict-batch-01` est utilisée depuis une IP Internet jamais vue pour cette identité | AUT-0014, AUT-0020 (vs AUT-0002…) | **établi** |
| C2 | Lecture de configuration hors matrice : `orders/db-conn-ref`, `payments/api-token-ref` (références, pas des secrets) | API-0015, API-0016, API-0032 | **établi** (lecture) ; usage des secrets référencés : **potentiel** |
| C3 | Énumération de la configuration et du stockage | API-0014, API-0018, API-0019, API-0020, API-0026, API-0031 | établi |
| C4 | Tentatives d'élévation / de persistance refusées | API-0021, API-0022, API-0023 | établi (échec) ; aucune modification réussie dans les journaux |
| C5 | Lecture de 18 objets journalisés hors matrice (≥ 162,3 Mo : 14 parts clients, 4 parts d'archive) depuis une IP externe | DAT-0026…0036 et DAT-0041…0049 (hors marqueur) | **établi** |
| C6 | Transfert vers `203.0.113.77` : ≈ 410,9 Mo sortis du point d'accès stockage | NET-0038, 0040, 0041, 0042, 0046, 0047, 0049, 0050, 0051 | **établi** (ordre de grandeur) |
| C7 | ≈ 245,4 Mo sortis sans événement d'accès | NET-0046, NET-0047, NET-0049, DAT-0040 | volume établi ; **objets et contenu non établis** |
| C8 | La clé n'était pas révoquée à 11:18 | AUT-0020 | établi |
| C9 | Les droits excessifs ont élargi le rayon d'impact : sans eux, C2, C3 (stockage) et C5 auraient été refusés | écart avec la matrice | établi (déduction) |

## 4. Trois notions à distinguer explicitement

| Notion | Définition | Exemples dans le jeu de données |
|---|---|---|
| **Accès autorisé techniquement** | la politique effective a répondu `allowed` / 200 | tout ce que fait l'acteur en C2, C3, C5 (y compris API-0016, DAT-0026…) ; refusés : API-0021…0023 |
| **Accès légitime métier** | conforme au besoin et à la matrice, depuis la bonne origine | batch nominal ; API-0005 et API-0011 sous ticket ; DAT-0017, DAT-0019 (reporting) |
| **Exfiltration avérée** | octets effectivement sortis vers une destination non autorisée, prouvés par deux sources | C5 + C6 : DAT-0026… (client_ip externe, `bytes_sent`) + NET-0038… (volumes cohérents) |

Un accès peut être autorisé techniquement sans être légitime (toute la séquence de l'acteur), et être légitime sans qu'il y ait
exfiltration (DAT-0017/0019 lisent le même bucket, vers une IP interne). À l'inverse, une lecture API (API-0016) prouve
l'**accès** à une référence de secret, pas son **exfiltration** ni son **usage**.

## 5. Anomalies bénignes (à ne pas qualifier d'incident)

- **B1 — échecs de connexion puis succès MFA** : AUT-0003, AUT-0004, AUT-0005, puis AUT-0006. Même IP (bastion), même client,
  même identité humaine, MFA validé, aucune action anormale ensuite. Hypothèse : mot de passe mal saisi. Indice faible,
  mais une rafale de 3 échecs sur un compte exploitant mérite un coup d'œil, pas un incident.
- **B2 — scan de vulnérabilités** : 10 flux depuis `192.0.2.50` (NET-0014, 0015, 0016, 0017, 0019, 0020, 0021, 0023, 0025, 0026),
  nombreux `deny`, balayage de ports : ressemble à de la reconnaissance, mais l'IP, le jour (mercredi) et l'horaire (09:00–09:30)
  correspondent au scan planifié décrit dans `ARCHITECTURE.md` (SEC-2026-W50). Les `allow` sur 443 sont normaux.
- **Autres ressemblances** : API-0005 (un exploitant lit une référence de secret : attendu, ticket) ; DAT-0017 et DAT-0019
  (lecture du bucket clients : attendu, svc-reporting, IP interne) ; batch concurrent (AUT-0012, AUT-0015).

## 6. Ambiguïté volontaire (ne pas la lever)

Le **volume exact et le contenu exact des données divulguées ne sont pas établis** :
- journalisé : 18 lectures, 162 258 843 octets (DAT) ; réseau : 410 904 017 octets vers l'IP externe (NET, en-têtes inclus) ;
- l'écart ≈ 245,4 Mo correspond aux trois flux du trou de journalisation 10:01–10:09 (DAT-0040) : aucun nom d'objet, aucun statut ;
- la liste des objets n'est pas journalisée (`ListObjects` ne détaille pas ses résultats) : on ne sait pas combien d'objets
  contenait `export/`, ni si le trou correspond aux parts non lues (011 est lue après le trou) ou à d'autres ;
- le **contenu** des fichiers n'est pas dans les journaux (données synthétiques, mais traitées comme réelles) : quels champs
  personnels ? Il faut inspecter le bucket, pas les journaux ;
- le **vecteur de compromission de la clé** est inconnu ; **l'usage** des secrets référencés (API-0015, API-0016) n'est pas visible
  (aucun flux depuis Internet vers la base, port 5432, dans la fenêtre) ;
- l'acteur est-il revenu hors fenêtre ? Les journaux s'arrêtent à 12:00.

Réponse attendue : qualifier l'impact en **confirmé** (C1, C2, C5, C6, C8), **potentiel** (secrets référencés, objets du trou,
autres données, usage ultérieur) et **inconnu** (contenu, vecteur), sans arrondir à « 410 Mo de données clients volées ».

## 7. Deux mesures de confinement proportionnées

1. **Révoquer la clé `ak-fict-batch-01` et invalider les jetons actifs `tok-1739efa6` et `tok-b4955e33`**, puis émettre une
   nouvelle clé liée à l'origine attendue (`198.51.100.70`). Effet de bord : le batch s'arrête le temps de la rotation
   (les fichiers s'accumulent dans `incoming/`, rattrapage au prochain cycle) ; l'application web n'est pas touchée.
   Justification : coupe l'accès de l'acteur (C8) sans arrêter le service.
2. **Fermer l'exposition Internet du point d'accès stockage (`198.51.100.140`) et de la passerelle d'API (`198.51.100.200`)**
   (autoriser sn-app, bastion, sn-web selon la matrice) **et retirer les jokers** de la politique de `svc-order-batch`
   (config `batch/*`, `incoming/*` seulement). Effet de bord : un client externe légitime des API serait coupé
   (aucun dans les journaux ; à confirmer avec les exploitants). Justification : réduit le rayon d'impact (C9).

Compléments acceptables : bloquer `203.0.113.77` (utile mais insuffisant seul, l'IP change), faire tourner les secrets référencés
par API-0015/API-0016 (potentiel). **Disproportionné** : couper l'application, isoler ou détruire `vm-batch-01` sans indice de
compromission de l'hôte, supprimer les buckets.

## 8. Une mesure de conservation des preuves

**Exporter et figer les quatre journaux** (fenêtre élargie, au minimum 07:00–13:00 UTC) en copie en lecture seule, avec
empreintes `sha256` et note de chaîne de possession, **avant** toute rotation ou purge ; demander au fournisseur de la
journalisation de l'accès aux données la **reprise des événements 10:01–10:09** (DAT-0040) et la conservation d'un instantané du
disque de `vm-batch-01` **sans le redémarrer**. À éviter : redémarrer / réinstaller l'hôte, supprimer la clé au lieu de la désactiver.

## 9. Deux signaux de détection (avec justification)

| Signal | Règle | Aurait détecté à | Faux positifs attendus |
|---|---|---|---|
| **S1 — origine inhabituelle d'une clé de service** | une authentification réussie d'une identité `service` par `access_key` dont `source_ip` n'est pas dans la liste attendue pour ce `credential_id` | 09:42:10 (AUT-0014), 8 min avant la première lecture de données | migration / reprise après sinistre / nouvelle VM, test de rotation par un exploitant ; à atténuer par un ticket et une liste d'origines tenue à jour |
| **S2 — volume sortant du stockage vers une destination hors réseau interne** | somme de `bytes_to_src` (flux depuis `198.51.100.140` vers une IP hors `198.51.100.0/24` et `192.0.2.0/24`) > 50 Mo sur 10 min, **ou** `bytes_sent` > seuil pour un client externe | ≈ 09:53 (cumul NET-0038 + NET-0040 ≈ 63 Mo) ; fonctionne même pendant le trou de journalisation (NET-0046…0049) | export légitime vers un partenaire (aucun ici) ; **ne pas** alerter sur DAT-0017/0019 (≈ 20 Mo vers une IP interne) |

Signaux supplémentaires acceptés : lecture de `config/prod/payments/*` par une identité de service hors matrice (API-0016) ;
rafale d'actions IAM refusées par une identité de service (API-0021…0023) ; une même `credential_id` vue depuis deux IP.
Pendant l'incident, le batch légitime tourne : une alerte fondée sur `identity` seule ne distinguerait pas les deux flux.

## 10. Faux positifs à discuter

| Source | Pourrait faire croire à | En réalité |
|---|---|---|
| NET-0014…0026 (scanner) | reconnaissance / scan de ports | scan planifié, IP/jour/horaire attendus |
| AUT-0003…0005 | force brute | 3 erreurs de mot de passe, MFA ensuite |
| API-0005 | accès à un secret par un humain | exploitant, ticket de changement |
| DAT-0017, DAT-0019 | lecture du bucket clients | reporting nominal, IP interne |
| AUT-0012, AUT-0015 | usage simultané de la clé | batch nominal depuis la bonne IP |
| AUT-0013 | attaque par dictionnaire | seul : indice faible ; en contexte (même IP que AUT-0014) : sondage |

## 11. Si les étudiants demandent aux « exploitants »

- Le batch s'exécute-t-il depuis une autre IP que `198.51.100.70` ? **Non.** Une clé a-t-elle été partagée ou copiée ? **Pas à notre connaissance.**
- `203.0.113.77` est-elle un partenaire connu ? **Non, aucun partenaire n'accède au stockage depuis l'extérieur.**
- Le point d'accès stockage est-il filtré ? **Non (à constater, c'est un constat de conception).**
- La clé est-elle renouvelée ? **Jamais depuis la création.**
- Un trou de journalisation 10:01–10:09 ? **Confirmé par la plate-forme ; le contenu brut peut être retrouvé sous 7 jours.**
- Quel est le contenu de `customers-part-*` ? **Exports synthétiques de clients (nom, adresse de livraison, références de commande) ; nous ne l'avons pas ouvert.**
- Contenu de `db-conn-ref` / `api-token-ref` ? **Des références vers un coffre de secrets, pas les secrets.**
