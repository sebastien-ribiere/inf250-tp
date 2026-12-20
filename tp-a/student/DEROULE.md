# Déroulé indicatif (45 à 60 minutes)

| Durée | Étape | Ce qu'on attend |
|---|---|---|
| 10 min | **Prise en main des sources** | Lire `ENONCE.md`, `ARCHITECTURE.md`, `DICTIONNAIRE_CHAMPS.md`. Ouvrir les 4 CSV (tableur ou Python), repérer les clés de corrélation, établir ce qui est « normal » dans la fenêtre. |
| 20 min | **Chronologie** | Construire la chronologie unifiée, comparer les accès à la matrice des permissions attendues, classer les événements (normal / anormal bénin / anormal à traiter / indéterminé), citer les IDs. |
| 15 min | **Impact, confinement, preuves** | Remplir les sections 3, 5 et 6 de la fiche : impact confirmé vs potentiel, deux mesures de confinement proportionnées, une mesure de conservation des preuves. |
| 10 min | **Restitution** | Répondre aux 3 questions de l'énoncé (constats et niveau de confiance ; actions ; mesures préventives, alertes, faux positifs) en 3 à 5 minutes. |

Repères :
- Si vous êtes en retard à la 30ᵉ minute, figez la chronologie et passez à l'impact : une chronologie partielle mais sourcée vaut mieux qu'une chronologie complète sans identifiants.
- Un tableur suffit : trier par `timestamp_utc`, filtrer par `identity`, `token_id` ou `source_ip`. Python 3 est une alternative (module `csv`).
- Les exploitants (formateur) répondent aux questions sur l'exploitation nominale. Notez les questions dans la section 8 de la fiche.
