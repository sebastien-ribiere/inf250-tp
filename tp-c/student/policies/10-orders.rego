# TP C - votre politique d'autorisation (Rego, OPA). Package IMPOSE : nereide.authz ; regle interrogee : allow.
#
# Entree fournie par le PEP (backend Nereide), construite UNIQUEMENT a partir d'un jeton Keycloak verifie :
#   input.method   "GET" | "DELETE" | ...         input.path     "/orders" ou "/orders/NRD-1001"
#   input.subject  nom d'utilisateur              input.roles    ["reader"] / ["reader", "manager"] ...
# Contrat avec le PEP : il n'autorise QUE si OPA repond {"result": true}. {"result": false} => 403.
# Toute autre reponse (regle non definie, politique absente, erreur...) => 503 et AUCUNE action.
#
# Exigences metier :
#   E1  un lecteur (role reader) ou un gestionnaire (role manager) peut LIRE les commandes (GET /orders, GET /orders/<id>) ;
#   E2  seul un gestionnaire peut SUPPRIMER une commande (DELETE /orders/<id>) ;
#   E3  tout le reste est refuse par defaut (autre methode, autre chemin, role inconnu, absence de role).
package nereide.authz

import rego.v1

# TODO E3 : que repond OPA tant que AUCUNE regle `allow` ne s'applique ? (testez : verify.ps1 et la valeur de X-Pep-Why)
#           Ajoutez ce qu'il faut pour que le PDP reponde TOUJOURS explicitement.

# TODO E1 : regle allow pour la lecture.

# TODO E2 : regle allow pour la suppression.
