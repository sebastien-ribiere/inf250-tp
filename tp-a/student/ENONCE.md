# TP A — Investigation d'un incident cloud (société Nereide)

INF250 · Sécurité du cloud · CESI Dijon · MICSI 25-27 · durée indicative : 45 à 60 minutes, en binôme ou trinôme.

> Tout est fictif : société, comptes, ressources, identifiants et adresses IP.
> Les adresses appartiennent aux plages de documentation (192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24).
> Les « données » mentionnées sont synthétiques. Aucun cloud, compte ou outil payant n'est nécessaire.

## 1. Contexte

Nereide est une société de logistique. Son application de suivi de commandes tourne dans un cloud (fictif et générique,
décrit dans `ARCHITECTURE.md`). Elle repose sur un frontal web, des traitements applicatifs (batch, reporting), un
stockage objet, une base de données et un service de configuration. Chaque traitement applicatif s'exécute avec une
**identité technique dédiée**.

Mercredi 9 décembre 2026, une revue d'accès automatisée émet l'alerte suivante, sans plus de détail :

> « Une identité technique a consulté des clés de configuration et des données qui ne figurent pas dans le périmètre
> attendu de son traitement. »

La direction demande à l'équipe sécurité, avec les exploitants, de qualifier ce qui s'est passé avant la fin de la matinée.

## 2. Périmètre

- **Fenêtre d'analyse** : du 2026-12-09 08:00:00 UTC au 2026-12-09 12:00:00 UTC (tous les horodatages sont en UTC).
- **Sources fournies** (dossier `data/`, format CSV, UTF-8, séparateur virgule) :
  `auth.csv` (authentifications), `api_audit.csv` (audit du plan de contrôle), `data_access.csv` (accès aux données),
  `network_flows.csv` (flux réseau). Les champs sont décrits dans `DICTIONNAIRE_CHAMPS.md`.
- **Référentiel** : inventaire d'architecture et matrice des permissions *attendues* dans `ARCHITECTURE.md`.
- Hors périmètre : toute action sur un système réel ; les journaux ne couvrent que la fenêtre ci-dessus.
  Il n'y a pas d'autre source (pas de journal de l'hôte, pas de SIEM).

## 3. Votre rôle

Vous êtes l'**équipe sécurité** de Nereide. Les exploitants (le formateur joue ce rôle) peuvent répondre à vos questions
sur le fonctionnement nominal, mais ils ne connaissent pas la cause de l'alerte. Vous ne disposez que des sources fournies.
Distinguez toujours ce que les journaux **établissent**, ce qu'ils **suggèrent** et ce qu'ils **ne permettent pas de dire**.

## 4. Livrables

1. La **fiche d'investigation** complétée (`FICHE_INVESTIGATION.md`) : chronologie, événements sources (par identifiant),
   niveau de confiance, impact confirmé / potentiel, actions, indicateurs.
2. (Option tableur) le modèle `chronologie_modele.csv` rempli pour la chronologie.
3. Une **restitution orale** de 3 à 5 minutes répondant aux 3 questions ci-dessous.

## 5. Questions de restitution

1. **Qu'est-il établi, probable, non établi ?** Quels accès anormaux, sur quelles ressources, par quelle identité et depuis
   où ? Y a-t-il eu transfert de données hors de l'environnement, et que ne peut-on pas affirmer faute de preuve ?
   Précisez votre niveau de confiance pour chaque constat.
2. **Que faites-vous maintenant ?** Proposez deux mesures de confinement proportionnées (avec leur effet de bord sur
   l'activité métier) et une mesure de conservation des preuves, dans l'ordre où vous les exécuteriez.
3. **Comment éviter que cela se reproduise, et le détecter plus tôt ?** Proposez des mesures préventives, puis **deux signaux
   de détection** (alertes) : pour chacun, la règle, le moment où il se serait déclenché dans la chronologie et les faux
   positifs pertinents que vous attendez dans les journaux fournis.

## 6. Conseils de méthode

- Un accès *autorisé techniquement* n'est pas forcément *légitime pour le métier*. Un accès inhabituel n'est pas forcément
  une attaque. Notez ce que chaque événement vous apprend et ce qu'il ne prouve pas.
- Corrélez par **horodatage** et par **identifiants** (identité, jeton, adresse IP, requête). Les identifiants d'événements
  (`AUT-…`, `API-…`, `DAT-…`, `NET-…`) sont stables : citez-les dans votre fiche.
- Tout n'est pas un incident : cherchez d'abord ce qui est normal pour cette fenêtre.
- Un tableur (tri, filtre) ou Python 3 suffit.
