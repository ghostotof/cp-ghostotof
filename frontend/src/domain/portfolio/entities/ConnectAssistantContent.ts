/**
 * Contenu de la page « Brancher votre assistant » (spec 0007, phase 2) : comment
 * ajouter le serveur MCP du site à un client MCP, ce qu'il sert par palier sans
 * connexion (anonyme et de base) et ce qu'il ne sert jamais, puis comment le
 * palier de confiance s'ouvre par une connexion MCP. Contenu statique par
 * langue : il décrit le serveur, il n'est pas éditable au backoffice.
 *
 * Les configurations à copier n'y figurent pas en texte : elles portent l'URL du
 * serveur, connue à l'exécution seulement (l'origine de la page). Le contenu dit
 * quelle configuration montrer (`McpClientConfigurationKind`), le domaine `mcp`
 * la construit (`clientConfiguration`).
 */
import type { McpClientConfigurationKind } from '../../mcp/entities/McpClientConfigurationKind'

export interface McpClientConfiguration {
  readonly kind: McpClientConfigurationKind
  /** Ce que copie le bouton, complément de « Copier » lu par les lecteurs d'écran. */
  readonly copyLabel: string
}

export interface McpClientGuide {
  /** Identifiant stable (ancre, sélecteur de test), indépendant de la langue. */
  readonly id: string
  readonly name: string
  readonly steps: readonly string[]
  readonly configuration: McpClientConfiguration
  /** Précision facultative sous la configuration (limite connue du client…). */
  readonly note?: string
}

/** Un contenu servi : le nom de l'outil MCP (non traduit) et ce qu'il rend. */
export interface McpServedTool {
  readonly tool: string
  readonly description: string
}

/** Le prompt du serveur : son nom (non traduit), ses arguments et ce qu'il fait. */
export interface McpServedPrompt {
  readonly heading: string
  readonly name: string
  readonly description: string
  readonly arguments: string
}

export interface McpTier {
  /** Palier de l'ADR 0003 dont l'outil sert les routes (`anonymous`, `base`). */
  readonly id: 'anonymous' | 'base'
  readonly heading: string
  readonly description: string
  readonly tools: readonly McpServedTool[]
}

/** Le guide de `clients.guides` qu'une entrée de la connexion décrit (même littéral des deux côtés). */
export type McpConnectionGuideId = 'claude-code' | 'claude-apps' | 'chatgpt' | 'phpstorm'

/**
 * Ce que la connexion dit d'un client : une procédure (`steps`, rendue en liste
 * ordonnée) ou un avis sur son état (`note`, rendu en paragraphe : « 1., 2. »
 * annoncé pour un état n'a pas de sens). Le champ présent donne le rendu.
 * Une procédure compte au moins une étape : le tuple non vide le fait vérifier par
 * `vue-tsc`, une liste ordonnée vide sous le nom du client n'annoncerait rien.
 */
export type McpConnectionEntry =
  | { readonly guideId: McpConnectionGuideId; readonly steps: readonly [string, ...string[]] }
  | { readonly guideId: McpConnectionGuideId; readonly note: string }

export interface ConnectAssistantContent {
  readonly eyebrow: string
  readonly title: string
  readonly introduction: readonly string[]
  readonly serverUrl: {
    readonly heading: string
    readonly description: string
    readonly copyLabel: string
  }
  readonly served: {
    readonly heading: string
    readonly description: string
    readonly tiers: readonly McpTier[]
    readonly prompt: McpServedPrompt
  }
  readonly neverServed: {
    readonly heading: string
    readonly items: readonly string[]
  }
  readonly privacy: {
    readonly text: string
    readonly linkLabel: string
  }
  /**
   * La connexion au palier de confiance (D-E), à part de `served` : `served`
   * ne liste que ce qui est servi sans connexion. Une entrée par client qui en
   * a une à décrire, `guideId` renvoyant au guide de `clients.guides`.
   */
  readonly connection: {
    readonly heading: string
    readonly paragraphs: readonly string[]
    /**
     * Mot qui précède le nom du client dans le titre de son bloc (« Depuis Claude
     * Code ») : ce nom est déjà le titre h3 du guide, sous « Configurer votre
     * client », et la navigation par titres ne doit pas le montrer deux fois.
     */
    readonly clientHeadingPrefix: string
    readonly byClient: readonly McpConnectionEntry[]
  }
  readonly clients: {
    readonly heading: string
    readonly description: string
    readonly guides: readonly McpClientGuide[]
  }
}
