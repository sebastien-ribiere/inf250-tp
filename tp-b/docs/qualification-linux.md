> **ATTENTION — document historique.** Les resultats ci-dessous ont ete obtenus sur Kubernetes reel avec la version des scripts
> **anterieure** aux corrections du Gardien (ciblage canonique, propriete par UID, suppression protegee, inventaire complet, fenetre B2.4).
> Ils ne valident PAS la version actuelle. Depuis les corrections, seuls des **doubles** ont ete executes (`evidence/doubles-run.txt`) ;
> aucune nouvelle qualification reelle n'a ete lancee avant la contre-revue. Les dossiers `evidence/qualif-*` sont donc perimes.

# Qualification Linux – résultats (formateur)

Hôte : Ubuntu 24.04.5, pwsh 7.7.1, docker 29.9.3, minikube v1.39.0, kubectl v1.36.0 (avertissement d'écart de version avec K8s 1.34, non bloquant), helm 3.16.4. Date : 2026-12-20.
**Qualification Linux uniquement, une machine, `amd64`.** Préparation, base et résultats bruts : `evidence/`.

## Base et instance
- Clone propre du bundle (sha256 `4af212e6…107d96` vérifié) dans `~/src/INF250/base/private-cloud-lab`, branche locale `pack-base` au SHA exact `1a89797346a9c21337324fa838ecb510d1fa957d`, arbre propre.
- Instance dédiée `inf250` (`-PortOffset 4200`), profil minimal 4 vCPU / 4096 Mo / 20 Go, K8s v1.34.0, Calico 3.31.7, kubeconfig dédié ; `lab.ps1 install` (installe aussi Argo CD/git-source, non utilisés par le pack).
- Aucune instance/recette INFAL112 n'était en cours (aucun processus `lab.ps1`/`pwsh`) ; un cluster `pcl-recette-linux` restait simplement démarré, laissé intact.

## Temps mesurés (`evidence/raw/02-deps-install.txt`, `03-image-pull-noeud.txt`, `qualif-*/`)
| Étape | Durée |
|---|---|
| `lab.ps1 deps` (manifeste Calico + chart Argo CD, sha256 vérifiés) | 2 s |
| Pull à froid de l'image du pack dans le nœud (2,2 Mo) | 2,6 s |
| `lab.ps1 install` (création de l'instance, Calico, git-source, Argo CD) | 112 s |
| Déploiement du pack, starter (4 deployments prêts) | 4,5–4,8 s (7,4 s au 1er essai) |
| Déploiement de la solution | 3,5–3,6 s |
| `verify` avant / après | ≈ 10,7 s / ≈ 19,5 s |
| `reset` (suppression des 2 namespaces) | ≈ 48,7 s |
| `lab.ps1 destroy` de l'instance | 10 s |
**Réserve** : « téléchargement » mesuré à chaud pour l'hôte (kicbase, images Calico/Argo CD déjà en cache Docker/minikube) ; seuls `deps` et le pull du pack ont été récupérés du réseau.

## Résultats (cycle complet exécuté 2 fois : `qualif-linux-final`, `qualif-linux-final-repeat`)
starter → `verify -Expect before` : **26/26** (MVP B0–B3) + **4/4** (B4) ; solution → `verify -Expect after` : **26/26** + **4/4** ; reset OK.
`test-refusals.ps1` : **11/11** refus attendus (kubeconfig global, 4 instances protégées, instance ≠ dossier, confirmation divergente, namespace sans propriété pour install et pour reset ; rien créé/supprimé par les refus).
| Matrice | Avant | Après | Observé |
|---|---|---|---|
| ConfigMap autorisée (jeton propre SA) | ALLOW | ALLOW | oui |
| Lecture Secrets par l'API | ALLOW | DENY | oui |
| frontend → backend | OK | OK | oui |
| Client non autorisé → backend | OK | DENY (timeout ≈ 4,5 s, contrôles valides) | oui |
| Workload | OK | OK | oui |
| Backend non-root | UID 0 | UID 10001 | oui |
| B4 conforme / non conforme (dry-run serveur) | ACCEPT / ACCEPT | ACCEPT / REJECT | oui |
Contrôle négatif des tests eux-mêmes : backend mis à 0 réplique → B2.4 devient `INVALIDE:controles` (et non un faux « DENY »).

## Limites et écarts
- Windows non exécuté (`docs/qualification-windows.md`). Une seule machine, une seule architecture (le digest est un index multi-arch, arm64 non testé).
- Sonde API depuis le pod : `wget` busybox sans vérification TLS (sonde de labo). Image busybox : pas de vraie application.
- Pas de GO propriétaire sur le socle (RC non validée) ; le pack n'a rien modifié du socle. L'install du socle déploie Argo CD même si inutile ici.
- Le pull de l'image du pack a aussi été effectué sur le démon Docker de l'hôte pour résoudre/qualifier le digest, puis l'image a été retirée.
