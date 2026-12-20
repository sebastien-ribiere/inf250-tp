# Limite de couverture de recette : P2 A (cas inter-namespace)

Mention ajoutee lors de la consolidation du depot (2026-12-20). Les preuves brutes de ce dossier n'ont PAS ete modifiees.

**P2 A est ACCEPTE comme limite de couverture de recette.**

Dans le cas inter-namespace (`15-p2a-cas-inter-namespace-reel.txt`), le garbage collector avait deja supprime
l'enfant (`Error from server (NotFound): configmaps "tiers-child-cross-ns" not found`) avant l'execution du reset.
- Prouve : la preservation du parent (temoin `tiers-demo/tiers-cm`, UID inchange avant/apres ; `tiers-demo` identique).
- NON demontre : le REFUS du reset sur cet enfant. Ce cas ne doit pas etre presente comme valide.

Voir aussi la section « P2 A » de `LISEZ-MOI.md` (constat identique ; ce fichier est couvert par `SHA256SUMS-recette2.txt` et n'a donc pas ete modifie, d'ou ce fichier voisin) et `STATUT-QUALIFICATION.md` a la racine.
