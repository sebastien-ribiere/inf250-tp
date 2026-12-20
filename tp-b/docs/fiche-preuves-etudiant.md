# Fiche de preuves – INF250 TP B (étudiant)

Nom : ……………………  Date : ……………  Instance : `inf250` (kubeconfig dédié : oui / non)

> Collez les sorties **sans jamais** afficher la valeur d'un Secret. Chaque preuve = commande + résultat + 1 phrase d'interprétation.

## B0 – Départ
| Élément | Preuve (sortie de `verify.ps1 -Expect after`) | Contrôle absent identifié |
|---|---|---|
| Instance + kubeconfig dédié | | |
| Frontend répond | | |
| Défauts relevés (FAIL) | | |

## B1 – Moindre privilège
| Test (identité = ServiceAccount `backend`) | Avant | Après | Preuve |
|---|---|---|---|
| Lire la ConfigMap `nereide-backend-config` | ALLOW | ALLOW | |
| Lire un Secret par l'API | ALLOW | DENY | |
| Lister les Secrets | ALLOW | DENY | |
| Lire une autre ConfigMap | ALLOW | DENY | |
Votre Role final (copie de la section `rules:`) : …
Pourquoi RBAC n'est-il pas « l'IAM du cloud » ? (2 phrases) : …

## B2 – Segmentation
| Test | Avant | Après | Preuve (sortie + durée) |
|---|---|---|---|
| Client autorisé → backend | OK | OK | |
| Frontend → backend | OK | OK | |
| Client non autorisé → backend | OK | échec réseau borné (timeout) | |
| Le frontend répond / DNS | OK | OK | |
Comment avez-vous distingué un *timeout réseau* d'une *application indisponible* ? …

## B3 – SecurityContext
| Contrôle | Avant | Après | Preuve |
|---|---|---|---|
| UID du backend (`id -u`) | 0 | ≠ 0 | |
| allowPrivilegeEscalation=false | non | oui | |
| capabilities drop ALL | non | oui | |
| seccomp RuntimeDefault | non | oui | |
| Service fonctionnel | oui | oui | |

## B4 (extension)
| Test | Résultat attendu | Preuve |
|---|---|---|
| Pod conforme, dry-run serveur | accepté | |
| Pod non conforme, dry-run serveur | rejeté (message `violates PodSecurity`) | |

## Limites et questions
Que ne couvre pas ce durcissement (ex. : images, chaîne d'approvisionnement, secrets réels, trafic sortant non filtré, nœud/hôte) ? …
