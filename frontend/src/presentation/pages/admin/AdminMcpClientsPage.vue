<script setup lang="ts">
import { computed, nextTick, reactive, ref, useTemplateRef } from 'vue'
import { useI18n } from 'vue-i18n'
import { refusalProvesStaleRow, useAdminMcpClients } from '../../../application/admin/mcp/useAdminMcpClients'
import BaseTextInput from '../../ui/BaseTextInput.vue'
import BaseTextarea from '../../ui/BaseTextarea.vue'
import { useFocusThenAnnounce } from '../../ui/useFocusThenAnnounce'
import type {
  AdminMcpClient,
  AdminMcpClientRegistration,
} from '../../../domain/admin/mcp/entities/AdminMcpClient'
import type { AdminMcpErrorReason, AdminMcpViolation } from '../../../domain/admin/mcp/errors/AdminMcpError'

/**
 * Les clients MCP du backoffice (#652, spec 0007 T13) : pré-enregistrer un client, réviser le nom et les
 * redirections d'un client pré-enregistré, supprimer n'importe quel client — ce qui coupe ses connexions.
 *
 * Ce que la page n'offre pas, et pourquoi :
 * - « Modifier » sur une ligne `cimd` : son document de métadonnées fait foi (le serveur refuserait par un 409) ;
 * - « Modifier » sur une ligne qui masque un domaine vérifié (R4) : réviser ses redirections entretiendrait le
 *   masquage (le serveur refuserait par un 422 typé) ; la ligne le dit par un texte visible, et se supprime.
 * Le bouton absent vaut mieux qu'un bouton désactivé : il n'y a rien à attendre, seulement un autre geste.
 */
const { t } = useI18n()
const { clients, isLoading, hasError, isLoaded, errorMessage, register, revise, remove } = useAdminMcpClients()

/** L'id de l'alerte du formulaire, que désignent les champs pendant qu'elle est affichée. */
const FORM_ERROR_ID = 'admin-mcp-client-error'
/** L'id de l'indice d'attente, que désignent les champs pendant qu'ils sont en lecture seule. */
const PENDING_HINT_ID = 'admin-mcp-client-pending'

/** Les trois champs saisis, dans l'ordre du formulaire : c'est aussi l'ordre où le focus cherche le premier refusé. */
type ClientField = 'clientId' | 'name' | 'redirectUris'
const CLIENT_FIELDS: readonly ClientField[] = ['clientId', 'name', 'redirectUris']

/** L'id de chaque champ, et celui du message d'erreur rendu sous lui (`<id>-error`), que son `aria-describedby` désigne. */
const FIELD_IDS: Record<ClientField, string> = {
  clientId: 'admin-mcp-client-id',
  name: 'admin-mcp-client-name',
  redirectUris: 'admin-mcp-client-redirects',
}
const FIELD_ERROR_IDS: Record<ClientField, string> = {
  clientId: 'admin-mcp-client-id-error',
  name: 'admin-mcp-client-name-error',
  redirectUris: 'admin-mcp-client-redirects-error',
}

/** Le message d'un champ requis laissé vide, refusé avant tout envoi (par des clés littérales, pour `no-missing-keys`). */
const REQUIRED_FIELD_KEYS: Record<ClientField, string> = {
  clientId: 'admin.mcpClients.fieldErrors.clientIdRequired',
  name: 'admin.mcpClients.fieldErrors.nameRequired',
  redirectUris: 'admin.mcpClients.fieldErrors.redirectUrisRequired',
}

/**
 * Le champ que désigne le chemin d'une violation du serveur (D-F, `ValidMcpClientFields`) : `redirectUris` comme
 * `redirectUris[2]` désignent le seul `<textarea>` des redirections, qui n'a pas un champ par ligne. `null` pour un
 * chemin que le formulaire ne saisit pas (`''`, une violation de l'objet entier), qui reste dans l'alerte.
 */
function fieldOfViolation(violation: AdminMcpViolation): ClientField | null {
  const path = violation.propertyPath
  if ('clientId' === path || 'name' === path) return path
  if ('redirectUris' === path || path.startsWith('redirectUris[')) return 'redirectUris'

  return null
}

/**
 * Les libellés des deux modes, par des clés littérales : la règle `no-missing-keys` du lint les vérifie, et
 * `Record` impose une clé à chaque mode (un mode ajouté au domaine casse `vue-tsc` ici).
 */
const REGISTRATION_LABEL_KEYS: Record<AdminMcpClientRegistration, string> = {
  preregistered: 'admin.mcpClients.registrations.preregistered',
  cimd: 'admin.mcpClients.registrations.cimd',
}

/** Une clé par raison d'`AdminMcpError` (R8), exhaustive par le même `Record`. */
const ERROR_KEYS: Record<AdminMcpErrorReason, string> = {
  'not-found': 'admin.mcpClients.errors.not-found',
  'client-id-taken': 'admin.mcpClients.errors.client-id-taken',
  'declared-by-document': 'admin.mcpClients.errors.declared-by-document',
  'id-of-verified-domain': 'admin.mcpClients.errors.id-of-verified-domain',
  validation: 'admin.mcpClients.errors.validation',
  unknown: 'admin.mcpClients.errors.unknown',
}

/** L'issue d'une mutation réussie, dite par la région d'annonce une fois le focus déplacé. */
type ClientOutcome = 'registered' | 'revised' | 'removed'

/** Une clé par issue, exhaustive par le même `Record`. */
const OUTCOME_KEYS: Record<ClientOutcome, string> = {
  registered: 'admin.mcpClients.outcome.registered',
  revised: 'admin.mcpClients.outcome.revised',
  removed: 'admin.mcpClients.outcome.removed',
}

/**
 * Ce que dit la région d'annonce (C-S6, tour 2) : l'issue d'une mutation réussie (`null` pour un échec, que son alerte
 * dit déjà), et le retour du formulaire à la création quand il s'est fait loin du focus de la personne — aucun titre
 * qu'elle lit ne le lui dit alors (`followModeChange`).
 */
interface Announcement {
  readonly outcome: ClientOutcome | null
  readonly backToCreation: boolean
}

/** L'UUID de la ligne en cours de révision (`AdminMcpClient.id`, jamais `clientId`), `null` en création. */
const editingId = ref<string | null>(null)
/** L'identifiant public du client révisé, montré sans être proposé à la saisie. */
const editingClientId = ref('')
const isSubmitting = ref(false)
/** L'UUID du client dont la suppression est en vol, `null` sinon. */
const removingId = ref<string | null>(null)

/**
 * Une seule mutation à la fois (C-S6). Les trois partagent l'`errorMessage` du composable, que chacune remet à
 * `null` en partant : une suppression lancée pendant un envoi effaçait l'erreur du formulaire, ou faisait lire
 * la 422 d'une révision au-dessus du tableau ; un second clic sur « Supprimer » envoyait un second DELETE, dont
 * le 404 disait « n'existe plus » d'un client que le premier venait de supprimer. Tant qu'une mutation est en
 * vol, « Modifier », « Supprimer », « Enregistrer » et « Annuler » sont désactivés, et chaque geste refuse aussi
 * dans le code : deux clics partis avant le rendu trouvent encore le bouton actif.
 */
const isMutating = computed(() => isSubmitting.value || null !== removingId.value)

/**
 * Les champs du formulaire en lecture seule tant que l'issue en vol peut le vider (C-S6, tour 2) : un envoi, dont le
 * succès vide le formulaire, ou la suppression du client en révision. Le focus reste dans le champ où la personne tape
 * pendant l'appel (tour 1) : sans ce gel, sa saisie disparaissait en silence avec le succès.
 * - `readonly` plutôt que `disabled` : un champ désactivé perd le focus, sort de l'ordre de tabulation et se lit mal ;
 *   en lecture seule, il garde le focus, se lit et se copie, et refuse seulement la frappe. L'indice que désigne
 *   `aria-describedby` dit pourquoi, comme `TranslationReadonlyHint` pendant une traduction.
 * - Plus étroit qu'`isMutating` : la suppression d'un autre client ne touche pas au formulaire, et la personne peut y
 *   saisir le client suivant pendant l'appel ; geler ce cas aussi refuserait une saisie qu'aucune issue n'efface.
 */
const isFormFrozen = computed(
  () => isSubmitting.value || (null !== removingId.value && removingId.value === editingId.value),
)

/** Les deux titres qui reçoivent le focus quand le bouton qui l'avait disparaît. */
const formHeading = useTemplateRef<HTMLHeadingElement>('formHeading')
const listHeading = useTemplateRef<HTMLHeadingElement>('listHeading')
/** Les boutons du formulaire, qu'un envoi remplace (« Annuler » disparaît avec la révision) : le focus qui y reste est perdu. */
const formActions = useTemplateRef<HTMLDivElement>('formActions')
/** Le formulaire : un focus qui y est quand il change de mode va à son titre (`followModeChange`). */
const formElement = useTemplateRef<HTMLFormElement>('formElement')

/** Ce que la région d'annonce dit : écrit un court délai après le déplacement du focus (`frontend-a11y.md`). */
const { announced, focusThenAnnounce, cancel: cancelAnnouncement, isUnmounted } = useFocusThenAnnounce<Announcement>()

/** L'issue, puis le retour à la création, en deux phrases du catalogue ; `''` tant que rien n'est annoncé. */
const outcomeText = computed<string>(() => {
  const announcement = announced.value
  if (null === announcement) return ''

  const sentences: string[] = []
  if (null !== announcement.outcome) sentences.push(t(OUTCOME_KEYS[announcement.outcome]))
  if (announcement.backToCreation) sentences.push(t('admin.mcpClients.backToCreation'))

  return sentences.join(' ')
})

/**
 * Le composable n'a qu'un `errorMessage` pour ses trois mutations ; la page retient le geste qui l'a produit,
 * pour dire l'échec là où il a eu lieu : près du formulaire, ou près du tableau pour une suppression.
 */
const errorPlace = ref<'form' | 'remove' | null>(null)

/** Les redirections se saisissent comme un texte, une par ligne ; elles ne deviennent une liste qu'à l'envoi. */
const form = reactive({ clientId: '', name: '', redirectUris: '' })

const isEditing = computed(() => null !== editingId.value)

/** La raison traduite de l'échec de la dernière mutation, ou `null` (rien à dire, ou une session finie que le bandeau dit seul). */
const errorText = computed<string | null>(() => {
  const error = errorMessage.value

  return null === error ? null : t(ERROR_KEYS[error.reason])
})

const formErrorShown = computed(() => null !== errorText.value && 'form' === errorPlace.value)
const removeErrorShown = computed(() => null !== errorText.value && 'remove' === errorPlace.value)

/**
 * Les champs requis laissés vides à la dernière soumission, refusée avant tout envoi (`missingFields`). Vidé à chaque
 * soumission, par `resetForm()` et par `startEdit()` ; la saisie ne l'efface pas : la marque dit ce que la dernière
 * soumission a refusé, la suivante la juge de nouveau.
 */
const missingFields = ref<readonly ClientField[]>([])

/** Le champ est rendu : l'identifiant ne l'est qu'en création (en révision, il est montré en texte). */
function isRendered(field: ClientField): boolean {
  return 'clientId' !== field || !isEditing.value
}

/** Les violations de la 422 de saisie affichée dans le formulaire, vide pour tout autre échec ou quand l'alerte n'y est pas. */
const shownViolations = computed<readonly AdminMcpViolation[]>(() => {
  const error = errorMessage.value

  return formErrorShown.value && null !== error && 'validation' === error.reason ? error.violations : []
})

/**
 * Le message rendu sous chaque champ, `''` s'il n'est pas marqué : le texte du catalogue pour un champ requis laissé
 * vide, sinon les messages du serveur qui désignent ce champ (D-F), qui ne recopient jamais la valeur saisie. Un champ
 * non rendu (l'identifiant en révision) n'a pas de message : sa violation reste dans l'alerte (`violationsText`).
 */
const fieldErrors = computed<Record<ClientField, string>>(() => {
  const messages: Record<ClientField, string[]> = { clientId: [], name: [], redirectUris: [] }
  for (const field of missingFields.value) messages[field].push(t(REQUIRED_FIELD_KEYS[field]))
  for (const violation of shownViolations.value) {
    const field = fieldOfViolation(violation)
    if (null !== field && isRendered(field)) messages[field].push(violation.message)
  }

  return {
    clientId: messages.clientId.join(' '),
    name: messages.name.join(' '),
    redirectUris: messages.redirectUris.join(' '),
  }
})

/** Le premier champ marqué, dans l'ordre du formulaire, `null` si aucun ne l'est. */
const firstInvalidField = computed<ClientField | null>(
  () => CLIENT_FIELDS.find((field) => '' !== fieldErrors.value[field]) ?? null,
)

/**
 * Ce que l'alerte ajoute sous la raison traduite d'une 422 de saisie, rendu par interpolation, jamais par `v-html` :
 * - sans violation lisible, le message composé par l'adaptateur (le `detail` du serveur, à défaut un texte générique) ;
 * - sinon, les seules violations qu'aucun champ rendu ne porte : un message déjà sous son champ n'est pas répété ;
 * - `null` s'il ne reste rien à dire.
 */
const violationsText = computed<string | null>(() => {
  const error = errorMessage.value
  if (null === error || 'validation' !== error.reason) return null
  if (0 === error.violations.length) return error.message

  const unattached = error.violations
    .filter((violation) => {
      const field = fieldOfViolation(violation)

      return null === field || !isRendered(field)
    })
    .map((violation) => violation.message)

  return 0 === unattached.length ? null : unattached.join(' ')
})

/**
 * `aria-describedby` d'un champ : l'alerte du formulaire, le message propre au champ, puis l'indice d'attente, chacun
 * seulement quand il est rendu (un IDREF vers rien est une faute) ; `undefined` quand aucun ne l'est, pour ne pas
 * rendre un attribut vide.
 */
function fieldDescribedBy(field: ClientField): string | undefined {
  const ids = [
    formErrorShown.value ? FORM_ERROR_ID : null,
    '' !== fieldErrors.value[field] ? FIELD_ERROR_IDS[field] : null,
    isFormFrozen.value ? PENDING_HINT_ID : null,
  ].filter((id): id is string => null !== id)

  return 0 === ids.length ? undefined : ids.join(' ')
}

/** `aria-invalid` d'un champ : `'true'` s'il est marqué, absent sinon (jamais `'false'`, qui n'apprend rien). */
function fieldInvalid(field: ClientField): 'true' | undefined {
  return '' !== fieldErrors.value[field] ? 'true' : undefined
}

/** Donne le focus au premier champ marqué, après le rendu qui l'a marqué ; `false` si aucun ne l'est. */
async function focusFirstInvalidField(): Promise<boolean> {
  await nextTick()
  const field = firstInvalidField.value
  if (null === field) return false

  const element = formElement.value?.querySelector<HTMLElement>(`#${FIELD_IDS[field]}`) ?? null
  element?.focus()

  return null !== element
}

/**
 * Les champs requis laissés vides, jugés comme le serveur les lirait : un identifiant ou un nom fait de blancs est vide,
 * et des redirections sans ligne utile (`parseRedirectUris`) n'en donnent aucune. Seuls les champs requis sont jugés
 * ici : la forme d'un identifiant, d'une URI ou leur nombre restent au serveur, seul juge (D-F), pour ne jamais tenir
 * deux copies d'une règle.
 */
function findMissingFields(): ClientField[] {
  const missing: ClientField[] = []
  if (!isEditing.value && '' === form.clientId.trim()) missing.push('clientId')
  if ('' === form.name.trim()) missing.push('name')
  if (0 === parseRedirectUris(form.redirectUris).length) missing.push('redirectUris')

  return missing
}

/**
 * « Chargement » tant que rien n'a été lu. La relecture qui suit une mutation garde ce qui est affiché (le
 * tableau, marqué `aria-busy`) : le remplacer par « Chargement » détruisait le bouton qui avait le focus, et le
 * focus tombait sur `body` (C-S6). La chaîne `hasError` → `!isLoaded` → vide reste celle du gabarit.
 */
const showsLoading = computed(() => isLoading.value && !isLoaded.value)

/** L'élément qui a le focus au départ d'un geste, `null` s'il n'est sur rien (`body`). */
function focusedElement(): HTMLElement | null {
  const active = document.activeElement

  return active instanceof HTMLElement && document.body !== active ? active : null
}

/**
 * Vrai si le focus n'est plus là où la personne l'a mis : sur `body` (le navigateur le retire d'un bouton qui devient
 * `disabled`), sur un élément sorti du document, ou dans l'une des zones `vanished`, ce que le geste vient de faire
 * disparaître ou de remplacer (la ligne supprimée, les boutons du formulaire, le formulaire qui change de mode). Partout
 * ailleurs, la personne y est allée pendant l'attente — saisir le nom d'un autre client, par exemple — et la page ne le
 * lui reprend pas (C-S6, tour 1).
 */
function focusIsLost(...vanished: readonly (HTMLElement | null)[]): boolean {
  const active = focusedElement()

  return (
    null === active || !active.isConnected || vanished.some((zone) => null !== zone && zone.contains(active))
  )
}

/**
 * Rend le focus à `element` s'il est perdu après l'appel. Jamais pris à un autre élément : la personne a pu aller
 * ailleurs pendant l'attente.
 */
function restoreFocusIfLost(element: HTMLElement | null): void {
  if (!focusIsLost() || null === element || !element.isConnected) return

  element.focus()
}

/** Le titre du formulaire, après le rendu : il nomme le mode (création ou révision) où le formulaire vient de passer. */
async function focusFormHeading(): Promise<void> {
  await nextTick()
  formHeading.value?.focus()
}

/**
 * Le formulaire vient de repasser de la révision à la création sous la personne, sans qu'elle l'ait demandé : une
 * révision réussie, un refus qui prouve la ligne périmée, la suppression du client révisé (C-S6, tour 2). Appelé
 * après le rendu.
 * - Un focus perdu, resté dans le formulaire (ses champs vidés, « Annuler » disparu) ou dans une zone `vanished` (la
 *   ligne supprimée) va au titre du formulaire, qui nomme le nouveau mode ; l'issue, s'il y en a une, est dite ensuite.
 * - Un focus parti ailleurs pendant l'attente (le tableau, le titre de la liste) y reste : l'annonce dit l'issue et le
 *   retour à la création, qu'aucun titre lu ne lui dit.
 * Un échec (`outcome` à `null`) ne s'annonce pas : son alerte le dit ; seul le retour à la création peut l'être.
 */
function followModeChange(outcome: ClientOutcome | null, ...vanished: readonly (HTMLElement | null)[]): void {
  if (!focusIsLost(formElement.value, ...vanished)) {
    focusThenAnnounce(null, { outcome, backToCreation: true })
  } else if (null !== outcome) {
    focusThenAnnounce(formHeading.value, { outcome, backToCreation: false })
  } else {
    formHeading.value?.focus()
  }
}

/** Le texte du `<textarea>` en liste : une redirection par ligne, blancs autour et lignes vides écartés. */
function parseRedirectUris(text: string): string[] {
  return text
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => '' !== line)
}

/** Seule une ligne pré-enregistrée qui ne masque aucun domaine vérifié se révise (R4). */
function isRevisable(client: AdminMcpClient): boolean {
  return 'preregistered' === client.registration && !client.shadowsVerifiedDomain
}

function registrationLabel(client: AdminMcpClient): string {
  return t(REGISTRATION_LABEL_KEYS[client.registration])
}

function resetForm(): void {
  editingId.value = null
  editingClientId.value = ''
  form.clientId = ''
  form.name = ''
  form.redirectUris = ''
  // L'échec d'un autre formulaire ne se lit pas au-dessus d'un formulaire vide.
  errorPlace.value = null
  missingFields.value = []
}

function startEdit(client: AdminMcpClient): void {
  if (isMutating.value) return

  // Un nouveau geste : l'issue déjà annoncée ne dit plus rien de la page.
  cancelAnnouncement()
  editingId.value = client.id
  editingClientId.value = client.clientId
  form.clientId = ''
  form.name = client.name
  form.redirectUris = client.redirectUris.join('\n')
  errorPlace.value = null
  missingFields.value = []
  // Le formulaire, plus haut, passe en révision : le focus y va, sans quoi le clavier resterait dans le tableau,
  // loin des champs à réviser. Son titre plutôt que le premier champ : il dit le mode, et le premier champ n'est
  // pas le même en création (l'identifiant) et en révision (le nom).
  void focusFormHeading()
}

/** « Annuler » disparaît avec la révision : le focus va au titre du formulaire vidé, sans quoi il tomberait sur `body`. */
function cancelEdit(): void {
  if (isMutating.value) return

  cancelAnnouncement()
  resetForm()
  void focusFormHeading()
}

async function handleSubmit(): Promise<void> {
  if (isMutating.value) return

  // Un champ requis vide est refusé ici, sans appel : le formulaire est `novalidate` (la bulle du navigateur ne se lit
  // pas comme le reste de la page). Chaque champ refusé est marqué et décrit, le focus va au premier ; pas d'alerte
  // globale, ni celle d'un échec précédent : elle parlerait d'une soumission qui n'est plus celle-ci.
  const missing = findMissingFields()
  missingFields.value = missing
  if (0 !== missing.length) {
    cancelAnnouncement()
    errorPlace.value = null
    await focusFirstInvalidField()

    return
  }

  // Lus avant l'appel : le focus, que le navigateur retire d'« Enregistrer » désactivé, et le client révisé (`null` en
  // création), que le succès efface du formulaire.
  const focused = focusedElement()
  const editing = editingId.value
  cancelAnnouncement()
  isSubmitting.value = true
  errorPlace.value = 'form'
  const redirectUris = parseRedirectUris(form.redirectUris)
  let succeeded = false

  try {
    // Chaque corps est construit champ par champ, jamais par décomposition du formulaire : le serveur refuse
    // une clé en trop (400), et `clientId` ne se révise pas.
    succeeded =
      null !== editing
        ? await revise(editing, { name: form.name, redirectUris })
        : await register({ clientId: form.clientId, name: form.name, redirectUris })

    // Vidé sur le seul succès de la mutation, même si la relecture qui suit a échoué (R10) : le client est
    // enregistré, et la liste dit elle-même son échec de lecture.
    if (succeeded) resetForm()
  } finally {
    isSubmitting.value = false
  }

  // Un refus qui prouve la ligne périmée (le 404, le 409 « déclaré par son document », le 422 « identifiant d'un
  // domaine vérifié » : `refusalProvesStaleRow`) quitte la révision (C-S6, tours 1 et 2) : chaque nouvel essai recevrait
  // le même refus, et le composable a déjà relu la liste, où la ligne n'est plus révisable. L'échec reste dit dans le
  // formulaire, que `resetForm()` aurait vidé de son alerte — comme la suppression d'un client en révision le fait
  // au-dessus du tableau. `editingId` n'a pas pu changer pendant l'appel : « Modifier », « Annuler » et « Supprimer »
  // refusent tant qu'une mutation est en vol.
  const leftRevision = !succeeded && null !== editing && refusalProvesStaleRow(errorMessage.value)
  if (leftRevision) {
    resetForm()
    errorPlace.value = 'form'
  }

  if (isUnmounted()) return
  await nextTick()

  if (null !== editing && (succeeded || leftRevision)) {
    // La révision est finie, réussie ou sans objet : le formulaire repasse en création sous la personne.
    followModeChange(succeeded ? 'revised' : null)
  } else if (succeeded) {
    // Une création réussie ne change pas de mode : le focus resté sur les boutons du formulaire va à son titre, puis
    // l'issue est dite ; un focus parti ailleurs pendant l'attente, un champ compris, y reste (R15).
    focusThenAnnounce(focusIsLost(formActions.value) ? formHeading.value : null, {
      outcome: 'registered',
      backToCreation: false,
    })
  } else if (focusIsLost(formElement.value) && (await focusFirstInvalidField())) {
    // Une 422 qui désigne des champs : le focus, resté dans le formulaire (« Enregistrer ») ou perdu, va au premier
    // champ refusé, qui lit l'alerte et son propre message ; un focus parti ailleurs pendant l'attente y reste (limite 9).
  } else {
    // Échec : l'alerte du formulaire le dit ; le focus revient là où la personne était.
    restoreFocusIfLost(focused)
  }
}

async function handleRemove(client: AdminMcpClient, event: MouseEvent): Promise<void> {
  // Refusé avant la confirmation : un second clic parti avant le rendu trouve « Supprimer » encore actif, et son
  // DELETE rendrait un 404 (« n'existe plus ») d'un client que le premier vient de supprimer.
  if (isMutating.value) return

  // Le décompte est celui de la dernière lecture : il peut avoir changé depuis, le serveur coupe toutes celles qui restent.
  // Trois formes (aucune, une, n connexions) : le nombre est passé en pluriel explicite, comme ailleurs dans le projet,
  // plutôt que de compter sur vue-i18n, qui le déduirait aussi du paramètre nommé `count`.
  const count = client.activeConnections
  const confirmed = window.confirm(t('admin.mcpClients.confirmRemove', { name: client.name, count }, count))
  if (!confirmed) return

  // Le bouton cliqué, pour lui rendre le focus si la suppression échoue (il est désactivé pendant l'appel), et sa
  // ligne, qu'une suppression réussie fait disparaître avec le focus qui y était resté.
  const clicked = event.currentTarget instanceof HTMLElement ? event.currentTarget : null
  const row = clicked?.closest('tr') ?? null
  cancelAnnouncement()
  errorPlace.value = 'remove'
  removingId.value = client.id
  let succeeded = false

  try {
    succeeded = await remove(client.id)
  } finally {
    removingId.value = null
  }

  // Le formulaire ne garde pas en révision un client qui n'existe plus : supprimé à l'instant, ou déjà disparu (404,
  // `refusalProvesStaleRow`). `editingId` n'a pas pu changer pendant l'appel : une mutation à la fois.
  const leftRevision = editingId.value === client.id && (succeeded || refusalProvesStaleRow(errorMessage.value))
  if (leftRevision) {
    resetForm()
    // `resetForm()` efface la place de l'erreur : un échec se dit toujours au-dessus du tableau.
    if (!succeeded) errorPlace.value = 'remove'
  }

  if (isUnmounted()) return
  await nextTick()

  if (leftRevision) {
    // Le formulaire a changé de mode sous la personne : son titre ou l'annonce le dit (`followModeChange`), la ligne
    // supprimée comptant parmi les endroits où le focus est perdu.
    followModeChange(succeeded ? 'removed' : null, row)
  } else if (succeeded) {
    // La ligne et son bouton ont disparu : un focus perdu, ou resté dans la ligne, va au titre de la liste, d'où la
    // lecture reprend, puis l'issue est dite. Un focus parti ailleurs pendant l'attente — la personne saisit déjà le
    // client suivant dans le formulaire — reste où il est : l'issue est dite sans le déplacer.
    focusThenAnnounce(focusIsLost(row) ? listHeading.value : null, { outcome: 'removed', backToCreation: false })
  } else {
    // Échec : l'alerte au-dessus du tableau le dit ; le focus revient au bouton cliqué, s'il existe encore.
    restoreFocusIfLost(null !== clicked && clicked.isConnected ? clicked : listHeading.value)
  }
}
</script>

<template>
  <div class="d-flex flex-column gap-4">
    <div class="surface-panel p-3 p-sm-4">
      <!-- `tabindex="-1"` : le titre reçoit le focus quand le formulaire change de mode sous la personne (« Modifier »,
           « Annuler », une révision réussie ou sans objet, la suppression du client révisé : `followModeChange`), sans
           entrer dans l'ordre de tabulation. -->
      <h2
        ref="formHeading"
        class="h6 fw-bold text-white mb-3"
        tabindex="-1"
      >
        {{ isEditing ? t('admin.mcpClients.edit') : t('admin.mcpClients.create') }}
      </h2>

      <form
        ref="formElement"
        novalidate
        @submit.prevent="handleSubmit"
      >
        <!-- L'identifiant public est celui que nomment les connexions et les consentements : il ne se révise
             pas (le serveur refuse la clé). En révision, il est montré plutôt que proposé à la saisie. -->
        <div
          v-if="isEditing"
          class="mb-3"
        >
          <p class="form-label text-body-secondary mb-1">
            {{ t('admin.mcpClients.clientIdLabel') }}
          </p>
          <p class="mb-1 fw-semibold text-white text-break">
            {{ editingClientId }}
          </p>
          <p class="form-text mb-0">
            {{ t('admin.mcpClients.clientIdImmutableHelp') }}
          </p>
        </div>
        <BaseTextInput
          v-else
          :id="FIELD_IDS.clientId"
          v-model="form.clientId"
          :label="t('admin.mcpClients.clientIdLabel')"
          :aria-describedby="fieldDescribedBy('clientId')"
          :aria-invalid="fieldInvalid('clientId')"
          :readonly="isFormFrozen"
          required
        >
          <p
            v-if="fieldErrors.clientId"
            :id="FIELD_ERROR_IDS.clientId"
            class="text-danger-emphasis small mt-1 mb-0"
          >
            {{ fieldErrors.clientId }}
          </p>
        </BaseTextInput>

        <BaseTextInput
          :id="FIELD_IDS.name"
          v-model="form.name"
          :label="t('admin.mcpClients.nameLabel')"
          :aria-describedby="fieldDescribedBy('name')"
          :aria-invalid="fieldInvalid('name')"
          :readonly="isFormFrozen"
          required
        >
          <p
            v-if="fieldErrors.name"
            :id="FIELD_ERROR_IDS.name"
            class="text-danger-emphasis small mt-1 mb-0"
          >
            {{ fieldErrors.name }}
          </p>
        </BaseTextInput>

        <BaseTextarea
          :id="FIELD_IDS.redirectUris"
          v-model="form.redirectUris"
          :label="t('admin.mcpClients.redirectUrisLabel')"
          :aria-describedby="fieldDescribedBy('redirectUris')"
          :aria-invalid="fieldInvalid('redirectUris')"
          :readonly="isFormFrozen"
          :rows="3"
          required
        >
          <p
            v-if="fieldErrors.redirectUris"
            :id="FIELD_ERROR_IDS.redirectUris"
            class="text-danger-emphasis small mt-1 mb-0"
          >
            {{ fieldErrors.redirectUris }}
          </p>
        </BaseTextarea>

        <!-- Rendu seulement pendant que les champs sont en lecture seule, qui le désignent alors (`isFormFrozen`). Placé
             sous eux : il ne décale pas les champs où la personne tape, mais son `v-if` décale les boutons du
             formulaire, qui sont alors désactivés (une mutation est en vol), le temps de l'appel. -->
        <p
          v-if="isFormFrozen"
          :id="PENDING_HINT_ID"
          class="form-text mb-3"
        >
          {{ t('admin.mcpClients.pendingReadonly') }}
        </p>

        <div
          v-if="formErrorShown"
          :id="FORM_ERROR_ID"
          class="text-danger-emphasis small mb-3"
          role="alert"
        >
          <p class="mb-0">
            {{ errorText }}
          </p>
          <p
            v-if="violationsText"
            class="mb-0"
          >
            {{ violationsText }}
          </p>
        </div>

        <div
          ref="formActions"
          class="d-flex gap-2"
        >
          <button
            type="submit"
            class="btn btn-gradient"
            :disabled="isMutating"
          >
            {{ t('admin.mcpClients.save') }}
          </button>
          <button
            v-if="isEditing"
            type="button"
            class="btn btn-outline-light"
            :disabled="isMutating"
            @click="cancelEdit"
          >
            {{ t('admin.mcpClients.cancel') }}
          </button>
        </div>
      </form>
    </div>

    <div class="surface-panel p-3 p-sm-4">
      <!-- Reçoit le focus quand la ligne supprimée emporte le bouton qui l'avait. -->
      <h2
        id="admin-mcp-clients-list-title"
        ref="listHeading"
        class="h6 fw-bold text-white mb-3"
        tabindex="-1"
      >
        {{ t('admin.mcpClients.listTitle') }}
      </h2>

      <!-- Toujours affichés, liste lue ou non : ce que coupe une suppression se lit avant le geste. -->
      <p class="text-body-secondary mb-2">
        {{ t('admin.mcpClients.removalWarning') }}
      </p>
      <p class="form-text mb-3">
        {{ t('admin.mcpClients.cimdNote') }}
      </p>

      <!-- La seule région d'annonce de la page, présente dès le montage et vide : seul son contenu change, écrit
           après le déplacement du focus (`useFocusThenAnnounce`). Hors du conteneur `aria-busy`, qui la ferait taire. -->
      <p
        role="status"
        class="text-body-secondary small mb-3"
      >
        {{ outcomeText }}
      </p>

      <p
        v-if="removeErrorShown"
        class="text-danger-emphasis small"
        role="alert"
      >
        {{ errorText }}
      </p>

      <p
        v-if="showsLoading"
        class="text-body-secondary mb-0"
      >
        {{ t('admin.mcpClients.loading') }}
      </p>
      <p
        v-else-if="hasError"
        class="text-danger-emphasis mb-0"
        role="alert"
      >
        {{ t('admin.mcpClients.loadError') }}
      </p>
      <!-- Non lue n'est pas vide (#748, R4) : « Aucun client » seulement une fois la liste lue. -->
      <p
        v-else-if="!isLoaded"
        class="text-body-secondary mb-0"
      >
        {{ t('admin.notLoaded') }}
      </p>
      <p
        v-else-if="0 === clients.length"
        class="text-body-secondary mb-0"
      >
        {{ t('admin.mcpClients.empty') }}
      </p>
      <!-- `position-relative` : l'en-tête « Actions » `visually-hidden` (position absolue) trouve son ancêtre
           positionné dans ce conteneur défilant, au lieu d'élargir la page à 320 px (#748, comme « Mes connexions MCP »).
           À 320 px le tableau y défile à l'horizontale : `tabindex="0"` le rend atteignable au clavier, qui le fait défiler
           aux flèches (WCAG 2.1.1, règle axe `scrollable-region-focusable`), et `role="region"` nommé par le titre de la
           liste dit ce que le focus vient d'atteindre. -->
      <div
        v-else
        class="table-responsive position-relative"
        role="region"
        aria-labelledby="admin-mcp-clients-list-title"
        tabindex="0"
        :aria-busy="isLoading"
      >
        <table class="table table-dark align-middle mb-0">
          <caption class="visually-hidden">
            {{ t('admin.mcpClients.caption') }}
          </caption>
          <thead>
            <tr>
              <th scope="col">
                {{ t('admin.mcpClients.columns.clientId') }}
              </th>
              <th scope="col">
                {{ t('admin.mcpClients.columns.name') }}
              </th>
              <th scope="col">
                {{ t('admin.mcpClients.columns.registration') }}
              </th>
              <th scope="col">
                {{ t('admin.mcpClients.columns.redirectUris') }}
              </th>
              <th scope="col">
                {{ t('admin.mcpClients.columns.activeConnections') }}
              </th>
              <th scope="col">
                <span class="visually-hidden">{{ t('admin.mcpClients.columns.actions') }}</span>
              </th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="client in clients"
              :key="client.id"
            >
              <!-- L'en-tête de la ligne, comme « Mes connexions MCP » : un lecteur d'écran annonce le client avant
                   chaque cellule. Un identifiant CIMD est une URL : `text-break` la coupe plutôt que d'élargir le tableau. -->
              <th
                scope="row"
                class="fw-normal text-break"
              >
                {{ client.clientId }}
              </th>
              <td>{{ client.name }}</td>
              <td>
                {{ registrationLabel(client) }}
                <!-- Le signal est un texte, pas une couleur ni une icône seule : il dit aussi le geste qui reste. -->
                <span
                  v-if="client.shadowsVerifiedDomain"
                  class="d-block form-text"
                >
                  {{ t('admin.mcpClients.shadowsVerifiedDomain') }}
                </span>
              </td>
              <td class="text-break">
                <ul class="list-unstyled mb-0">
                  <!-- Clé par position : rien ne garantit ici deux redirections distinctes, et la liste ne se réordonne pas. -->
                  <li
                    v-for="(uri, index) in client.redirectUris"
                    :key="index"
                  >
                    {{ uri }}
                  </li>
                </ul>
              </td>
              <td>{{ client.activeConnections }}</td>
              <td class="text-end text-nowrap">
                <button
                  v-if="isRevisable(client)"
                  type="button"
                  class="btn btn-sm btn-outline-light me-2"
                  :disabled="isMutating"
                  @click="startEdit(client)"
                >
                  {{ t('admin.mcpClients.editAction') }}
                </button>
                <button
                  type="button"
                  class="btn btn-sm btn-outline-danger"
                  :disabled="isMutating"
                  @click="handleRemove(client, $event)"
                >
                  {{ t('admin.mcpClients.deleteAction') }}
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
  </div>
</template>

<style scoped>
/* Comme « Mes connexions MCP » : un conteneur sans hauteur imposée n'a jamais à défiler à la verticale (#748, constat 18). */
.table-responsive {
  overflow-y: hidden;
}
</style>
