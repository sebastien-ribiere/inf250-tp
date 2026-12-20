# Grille d'évaluation — TP A (formateur, ne pas distribuer)

Barème sur 20. Évaluer le raisonnement et la traçabilité (IDs), pas l'exhaustivité.

| Critère | Pts | Insuffisant (0) | Partiel | Attendu (max) |
|---|---|---|---|---|
| **1. Exploitation des sources et corrélation** | 3 | un seul fichier lu ; pas de lien entre sources | corrèle par IP ou par jeton, pas les deux | relie `token_id` (AUT/API/DAT), `source_ip`/`client_ip` et flux NET ; repère deux jetons simultanés pour `svc-order-batch` |
| **2. Chronologie sourcée** | 4 | récit sans IDs | jalons principaux, IDs incomplets | jalons 09:42 (AUT-0014), énumération, lectures hors périmètre, IAM refusé, lectures de données, trou 10:01–10:09, retour 11:18 ; IDs exacts |
| **3. Qualification : matrice et trois notions** | 3 | « tout est anormal » ou « tout est autorisé donc normal » | distingue autorisé / refusé | distingue explicitement autorisé techniquement, légitime métier, exfiltration avérée ; cite l'écart à la matrice (droits excessifs) |
| **4. Anomalies bénignes et faux positifs** | 2 | classe scan ou échecs de connexion en incident | les repère sans argumenter | B1 et B2 écartés avec arguments (IP, horaire, MFA, ticket) ; mentionne le reporting et les exploitants |
| **5. Impact : confirmé / potentiel / inconnu** | 3 | annonce « X Mo volés » ou « rien prouvé » | distingue sans citer l'écart | établit ≥ 162 Mo journalisés et ≈ 411 Mo en flux ; reconnaît que volume et contenu exacts ne sont pas établis (trou 10:01–10:09) |
| **6. Confinement, preuves** | 2 | action disproportionnée (tout couper) ou aucune | une mesure pertinente | 2 mesures proportionnées avec effet de bord métier ; 1 mesure de conservation des preuves (export figé + hash, pas de redémarrage) |
| **7. Détection et prévention** | 2 | « mettre un antivirus » | signaux génériques | 2 signaux justifiés (origine d'une clé ; volume sortant) avec moment de détection et faux positifs ; moindre privilège, restriction d'origine, rotation |
| **8. Restitution** | 1 | non structurée | répond à 2 questions | répond aux 3 questions en 5 minutes, confiance explicite |

## Pénalités et signaux d'alerte

- −1 : attribution d'une intention ou d'un acteur nommé non fondés (« concurrent », « pays X »).
- −1 : affirme que `vm-batch-01` est compromise (aucun journal d'hôte).
- −1 : classe C2 (références de secrets) comme « secrets volés » sans nuance.
- −1 : mesure de confinement qui coupe le frontal web ou les paiements.
- Bonus (max +1) : propose de vérifier les lectures du bucket clients du trou 10:01–10:09 auprès de la plate-forme de journalisation.

## Seuils indicatifs

| Note | Lecture |
|---|---|
| 16–20 | investigation exploitable par une équipe de réponse à incident |
| 12–15 | chronologie correcte, qualification d'impact à affiner |
| 8–11 | repère l'incident, ne distingue pas autorisé / légitime / exfiltré |
| < 8 | confond anomalies bénignes et incident, ou conclut sans preuve |

## Auto-évaluation étudiante (optionnelle, 3 min)

Qu'est-ce qui, dans votre fiche, est un fait sourcé ? Une inférence ? Une hypothèse ? Qu'auriez-vous demandé aux exploitants ?
