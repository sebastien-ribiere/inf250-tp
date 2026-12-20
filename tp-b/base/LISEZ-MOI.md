# Socle `private-cloud-lab` (bundle verifiable)

| Element | Valeur |
|---|---|
| Fichier | `rc-linux-01-j1.bundle` (bundle git, 2 100 961 octets) |
| sha256 | `4af212e64dda3bc7b12dbd83a5964acedffa2d3b959c3377e786eebd6e107d96` |
| Reference | `refs/heads/rc/linux-01-j1` = commit `1a89797346a9c21337324fa838ecb510d1fa957d` (release candidate qualifiee Linux, non validee par le proprietaire) |

Verification (Linux/macOS) :
```sh
sha256sum -c SHA256SUMS            # attendu : rc-linux-01-j1.bundle: OK
git bundle verify rc-linux-01-j1.bundle
git clone rc-linux-01-j1.bundle private-cloud-lab && cd private-cloud-lab
git checkout -b pack-base 1a89797346a9c21337324fa838ecb510d1fa957d && git rev-parse HEAD   # doit afficher le SHA ci-dessus
```
Windows : `(Get-FileHash .\rc-linux-01-j1.bundle -Algorithm SHA256).Hash.ToLower()` doit donner le sha256 ci-dessus, puis les memes commandes `git`.
Le pack ne modifie jamais ce socle ; le clone est utilise en lecture (le dossier `.work/` du clone est genere par le socle).
