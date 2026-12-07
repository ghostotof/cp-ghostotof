<?php

declare(strict_types=1);

namespace App\Shared\Domain\Security;

/**
 * Le nom de la revendication du JWT de session qui porte l'**identifiant du
 * compte** (UUID v7, forme RFC 4122) pour lequel le jeton a été créé (#732) :
 * posée à la création du jeton ({@see \App\Security\Authentication\Infrastructure\Jwt\CredentialsVersionClaimListener}),
 * lue à chaque requête de l'API par
 * {@see \App\Security\Authentication\Infrastructure\Security\SessionOfAnotherAccountRefusalListener}.
 *
 * **Pourquoi elle existe** : le fournisseur d'utilisateurs recharge le compte par
 * son nom d'utilisateur, que le JWT porte déjà. Le JWT d'un compte supprimé servait
 * donc le compte recréé sous le même nom (`app:user:create`, ou une réinvitation
 * de la même adresse, dont le nom est dérivé) pendant le reste de `token_ttl`, avec
 * les rôles du nouveau compte : les deux versions d'identifiants valent 0, `cv` ne
 * les distingue pas. L'identifiant, lui, change à chaque création.
 *
 * Dans `Shared` pour la même raison que `cv` ({@see CredentialsVersionClaim}) : les
 * contextes qui écrivent et qui lisent citent le même nom sans que l'un importe
 * l'autre ; une revendication écrite sous une orthographe et lue sous une autre
 * laisserait passer, ou refuserait, toutes les sessions.
 *
 * **`aid` et pas `sub`** : `sub` est la revendication standard du sujet, et un
 * lecteur la prendrait pour l'identifiant par lequel le fournisseur charge le
 * compte. Or celui-ci reste le nom d'utilisateur (`user_id_claim` n'est pas réglé
 * dans `lexik_jwt_authentication.yaml`) : `sub` ne dirait pas ce qu'elle est.
 *
 * **Courte et neutre** : un JWT n'est qu'encodé, pas chiffré, il est lisible par qui
 * détient le cookie. `aid` ne dit pas ce qu'elle protège, et l'UUID v7 d'un compte
 * ne dit rien d'un secret : il figure déjà dans les journaux d'audit comme seule
 * désignation du compte.
 */
final class AccountIdClaim
{
    public const string NAME = 'aid';
}
