# Qualification Windows (non exécutée dans cet environnement)

Pré-requis : PowerShell 7, Docker Desktop (WSL2), `minikube >= 1.39.0`, `kubectl ~1.34`, `helm >= 3.16`, `git`, `tar.exe`.
Utiliser un nom d'instance dédié et **ne jamais** viser `chaos-lab`, `opsboard-lab` ou un profil existant. Exécuter dans un terminal `pwsh`.

```powershell
# 1. Base propre depuis le bundle (verifier le SHA)
$b = '<chemin>\rc-linux-01-j1.bundle'
(Get-FileHash $b -Algorithm SHA256).Hash.ToLower()     # attendu : 4af212e64dda3bc7b12dbd83a5964acedffa2d3b959c3377e786eebd6e107d96
git clone $b private-cloud-lab; cd private-cloud-lab
git checkout -b pack-base 1a89797346a9c21337324fa838ecb510d1fa957d; git rev-parse HEAD

# 2. Instance dediee inf250 (profil minimal 4 vCPU / 4096 Mo / 20 Go), temps mesures
pwsh -NoProfile .\lab.ps1 doctor  -Instance inf250 -PortOffset 4200
(Measure-Command { pwsh -NoProfile .\lab.ps1 deps    -Instance inf250 -PortOffset 4200 }).TotalSeconds   # telechargement
(Measure-Command { pwsh -NoProfile .\lab.ps1 install -Instance inf250 -PortOffset 4200 }).TotalSeconds   # creation de l'instance

# 3. Qualification du pack : starter -> verify(before) -> solution -> verify(after) -> reset (traces dans evidence\)
cd <chemin>\tp-b-hardening
$S  = '<chemin>\private-cloud-lab'
$KC = "$S\.work\instances\inf250\kubeconfig"        # chemin canonique exact exige
Get-FileHash $KC -Algorithm SHA256 | Out-Null
pwsh -NoProfile -File .\tests\doubles\run-doubles.ps1                # prealable : tests sur doubles (python3 requis ; faux kubectl non Windows : voir note)
pwsh -NoProfile -File .\scripts\qualify.ps1 -SocleRoot $S -Kubeconfig $KC -Instance inf250 -Tag windows-01
pwsh -NoProfile -File .\scripts\test-refusals.ps1 -SocleRoot $S -Kubeconfig $KC -Instance inf250

# 4. Preuves d'integrite avant/apres : sha256 de ~\.kube\config, `minikube profile list`, `docker ps -a` (aucun autre cluster touche)
# 5. Destruction de L'instance dediee uniquement (jamais automatique)
pwsh -NoProfile .\lab.ps1 destroy -Instance inf250 -ConfirmInstance inf250
minikube profile list    # inf250 absent ; les autres profils inchanges
```
Note : le double `tests/doubles/kubectl` est un script python3 a shebang (Linux/macOS) ; le sauter sous Windows (les doubles ont ete valides sous Linux). Le controle « kubeconfig prive » (droits Unix) n'existe pas sous Windows : seul le chemin canonique sans lien est verifie.
Points de vigilance Windows : (a) chemin du kubeconfig attendu `...\instances\inf250\kubeconfig` ; (b) `verify.ps1` ecrit un
kubeconfig temporaire (jeton) dans `.work\` du pack, supprime en fin d'execution (ACL du profil utilisateur) ; (c) les sondes
reseau s'executent dans les pods (busybox), donc independantes de l'OS hote ; (d) l'epinglage par digest est un index multi-architecture.
