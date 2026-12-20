# Inventaire d'architecture et permissions attendues — Nereide

> Cloud **fictif et générique**. Les notions « identité », « jeton », « politique d'accès » y sont volontairement simplifiées.
> Elles ne reproduisent pas fidèlement le modèle IAM d'un fournisseur réel ni le RBAC de Kubernetes : n'en tirez aucune
> équivalence exacte.

## 1. Zones réseau et adresses

| Zone | Plage / adresse | Contenu |
|---|---|---|
| Administration | 192.0.2.0/24 | bastion d'administration `192.0.2.10` ; scanner de vulnérabilités `192.0.2.50` |
| sn-web | 198.51.100.0/27 | `vm-web-01` (frontal web) `198.51.100.10` |
| sn-app | 198.51.100.64/27 | `vm-batch-01` (traitement batch) `198.51.100.70` ; `vm-report-01` (reporting) `198.51.100.90` |
| sn-data | 198.51.100.128/27 | point d'accès stockage objet `198.51.100.140` ; base `db-orders-prod` `198.51.100.150` |
| sn-mgmt | 198.51.100.192/27 | passerelle d'API du plan de contrôle (config, stockage, compute, IAM) `198.51.100.200` |
| « Internet » | 203.0.113.0/24 | clients et tiers (dans ce TP, tout ce qui n'est pas Nereide) |

## 2. Ressources

| Ressource | Nature | Contenu |
|---|---|---|
| `config/prod/…` | service de configuration | `orders/feature-flags` ; `orders/db-conn-ref` (référence à un secret, pas le secret) ; `payments/api-token-ref` (référence) ; `batch/schedule` |
| `bkt-orders-synth` | stockage objet | commandes synthétiques : `incoming/` (entrées du batch), `processed/` (sorties), `archive/` |
| `bkt-customers-synth` | stockage objet | exports clients synthétiques (`export/customers-part-NNN.csv`) |
| `bkt-exports-tmp` | stockage objet | zone temporaire d'exports |
| `db-orders-prod` | base de données | tables `orders`, `orders_status` |

## 3. Identités

| Identité | Type | Usage |
|---|---|---|
| `svc-web-frontend` | service | frontal web (jeton de charge de travail, renouvelé chaque heure) |
| `svc-order-batch` | service | traitement batch de réconciliation des commandes, toutes les 30 minutes, depuis `vm-batch-01` |
| `svc-reporting` | service | reporting quotidien (vers 09:15 UTC) |
| `a.martin`, `j.leroy` | humain, rôle exploitant | administration courante, via bastion, avec MFA |
| `s.dubois` | humain, rôle sécurité | lecture des journaux ; pas d'accès aux données |

Un identifiant de jeton (`token_id`) est délivré à chaque authentification réussie et référencé dans les journaux d'audit.

## 4. Matrice des permissions **attendues**

« — » = aucune permission attendue. Les ressources non citées ne sont pas attendues pour l'identité.

| Identité | Origine attendue | Configuration | Stockage objet | Base | IAM |
|---|---|---|---|---|---|
| `svc-order-batch` | `198.51.100.70` uniquement | lecture `config/prod/batch/*` | lecture `bkt-orders-synth/incoming/*` ; écriture `bkt-orders-synth/processed/*` | — | — |
| `svc-web-frontend` | `198.51.100.10` | lecture `config/prod/orders/feature-flags` | — | lecture/écriture `orders`, `orders_status` | — |
| `svc-reporting` | `198.51.100.90` | — | lecture `bkt-customers-synth/export/*` | — | — |
| `a.martin`, `j.leroy` (exploitants) | bastion `192.0.2.10`, avec MFA | lecture `config/prod/*` ; écriture `config/prod/orders/feature-flags` **avec ticket de changement** | lister buckets et objets ; **pas** de lecture du contenu des objets | — | — |
| `s.dubois` (sécurité) | poste d'administration | — | — | — | lecture (lister les identités) |

Autres règles attendues : toute modification de configuration porte un ticket de changement (`CHG-…`) ; les actions IAM
(création de clé, attachement de politique) sont réservées à un processus d'administration dédié, absent de cette fenêtre.

## 5. Flux réseau attendus

| De → Vers | Port | Attendu ? |
|---|---|---|
| Internet → sn-web | 443 | oui |
| sn-web → base | 5432 | oui |
| sn-app → stockage, passerelle d'API | 443 | oui |
| bastion → passerelle d'API | 443 | oui |
| scanner `192.0.2.50` → tout le réseau interne | divers | **uniquement** le mercredi 09:00–09:30 UTC (scan planifié, ticket SEC-2026-W50) |
| Internet → stockage, base ou passerelle d'API | tous | non |
| sn-app → Internet | tous | non |

## 6. Points de vigilance de l'exploitation (à connaître)

- Les journaux de données (`data_access.csv`) sont produits par le point d'accès stockage et la base ; leur livraison au
  collecteur peut connaître des interruptions.
- Les horodatages des flux réseau correspondent au **début** du flux.
- La règle de politique d'accès réellement appliquée à chaque identité n'est **pas** fournie : c'est à vous de déduire,
  à partir des journaux, ce qui a été autorisé ou refusé.
