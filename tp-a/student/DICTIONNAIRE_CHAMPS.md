# Dictionnaire des champs

Quatre fichiers CSV dans `data/` : UTF-8, séparateur `,`, fins de ligne `\n`, première ligne = en-têtes, champs vides = non applicable.
**Tous les horodatages sont en UTC**, format ISO 8601 `AAAA-MM-JJThh:mm:ssZ`. Les fichiers sont triés par horodatage croissant.
Chaque événement porte un `event_id` stable et unique : `AUT-nnnn`, `API-nnnn`, `DAT-nnnn`, `NET-nnnn`.

## auth.csv — authentifications

| Champ | Description |
|---|---|
| `event_id` | identifiant de l'événement (`AUT-…`) |
| `timestamp_utc` | instant de la tentative |
| `identity` | identité qui s'authentifie (peut ne pas exister) |
| `identity_type` | `human` ou `service` |
| `auth_method` | `password_mfa`, `access_key` (clé d'accès statique), `workload_token` (jeton de charge de travail) |
| `credential_id` | identifiant de la clé ou du jeton de charge de travail présenté (`-` pour un humain) |
| `source_ip` | adresse source de la tentative |
| `user_agent` | client déclaré (déclaratif, falsifiable) |
| `mfa` | `yes`, `no` ou `n/a` |
| `result` | `success` ou `failure` |
| `failure_reason` | motif en cas d'échec (`bad_password`, `unknown_identity`, …) |
| `token_id` | jeton délivré en cas de succès ; **clé de corrélation** avec `api_audit.csv` et `data_access.csv` |

## api_audit.csv — audit du plan de contrôle (API de gestion)

| Champ | Description |
|---|---|
| `event_id` | `API-…` |
| `timestamp_utc` | instant de l'appel |
| `request_id` | identifiant de requête |
| `token_id` | jeton utilisé pour l'appel |
| `identity` | identité propriétaire du jeton |
| `source_ip` | adresse source de l'appel |
| `service` | `config`, `storage`, `compute`, `iam` |
| `action` | opération (`GetConfig`, `PutConfig`, `ListConfigKeys`, `ListBuckets`, `ListObjects`, `DescribeInstances`, `CreateAccessKey`, `AttachPolicy`, `ListIdentities`, …) |
| `resource` | ressource visée (`*` = ensemble) |
| `result` | `allowed` ou `denied` (décision de la politique d'accès) |
| `http_status` | code de retour |
| `change_ticket` | ticket de changement associé, le cas échéant |

## data_access.csv — accès aux données (plan de données)

| Champ | Description |
|---|---|
| `event_id` | `DAT-…` |
| `timestamp_utc` | instant de la requête |
| `request_id` | identifiant de requête |
| `token_id` | jeton utilisé |
| `identity` | identité propriétaire du jeton |
| `client_ip` | adresse du client qui accède aux données |
| `resource_type` | `object` (stockage objet) ou `db_table` |
| `resource` | `bucket/chemin/objet` ou `base/table` |
| `operation` | `read` ou `write` ; `LOG_GAP` = marqueur technique de journalisation |
| `http_status` | code de retour |
| `bytes_sent` | octets envoyés **au client** (lecture) |
| `bytes_received` | octets reçus **du client** (écriture) |
| `log_note` | commentaire de la plate-forme de journalisation, le cas échéant |

## network_flows.csv — flux réseau (enregistrements agrégés par connexion)

| Champ | Description |
|---|---|
| `event_id` | `NET-…` |
| `timestamp_utc` | **début** du flux |
| `duration_s` | durée en secondes |
| `src_ip`, `dst_ip` | initiateur et destinataire de la connexion |
| `dst_port` | port de destination |
| `protocol` | `tcp` |
| `action` | `allow` ou `deny` (décision du pare-feu) |
| `bytes_to_dst` | octets de l'initiateur vers le destinataire |
| `bytes_to_src` | octets du destinataire vers l'initiateur (réponse) |

Les flux n'ont **pas** de jeton ni d'identité : on les rapproche des autres sources par adresses IP et fenêtre de temps.
Les volumes réseau incluent les en-têtes et le chiffrement ; ils ne sont pas strictement égaux aux octets applicatifs.

## Pistes de corrélation (sans solution)

- `token_id` relie authentification, audit API et accès aux données.
- `source_ip` / `client_ip` relie les journaux applicatifs aux flux réseau.
- `credential_id` relie plusieurs authentifications à une même clé.
- Un même `identity` peut avoir plusieurs jetons simultanés.
