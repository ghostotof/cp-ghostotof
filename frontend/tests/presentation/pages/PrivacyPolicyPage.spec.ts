import { describe, expect, it } from 'vitest'
import { mount } from '@vue/test-utils'
import PrivacyPolicyPage from '../../../src/presentation/pages/PrivacyPolicyPage.vue'
import { PORTFOLIO_CONTENT_REPOSITORY } from '../../../src/application/portfolio/usePortfolioContent'
import { StaticPortfolioContentRepository } from '../../../src/infrastructure/portfolio/StaticPortfolioContentRepository'
import { createAppI18n } from '../../../src/presentation/i18n'
import { expectNoAccessibilityViolation } from '../../support/axe'
import type { Locale } from '../../../src/domain/portfolio/entities/Locale'

function mountPrivacyPolicyPage(locale: Locale = 'fr') {
  const i18n = createAppI18n()
  i18n.global.locale.value = locale

  return mount(PrivacyPolicyPage, {
    global: {
      plugins: [i18n],
      provide: { [PORTFOLIO_CONTENT_REPOSITORY as symbol]: new StaticPortfolioContentRepository() },
    },
  })
}

describe('PrivacyPolicyPage', () => {
  it('affiche le titre de la page et sa date de dernière mise à jour (locale par défaut)', () => {
    const repository = new StaticPortfolioContentRepository()
    const privacyPolicy = repository.getPrivacyPolicyContent('fr')
    const wrapper = mountPrivacyPolicyPage()

    expect(wrapper.text()).toContain(privacyPolicy.title)
    expect(wrapper.text()).toContain(privacyPolicy.lastUpdated)
  })

  it('détaille les cookies strictement nécessaires posés par le site (BEARER et XSRF-TOKEN)', () => {
    const wrapper = mountPrivacyPolicyPage()

    expect(wrapper.text()).toContain('BEARER')
    expect(wrapper.text()).toContain('XSRF-TOKEN')
  })

  it("mentionne le droit d'exercer ses droits RGPD via l'adresse de contact du site", () => {
    const wrapper = mountPrivacyPolicyPage()

    expect(wrapper.text()).toContain('contact@cp-ghostotof.com')
    expect(wrapper.text()).toContain('CNIL')
  })

  it('utilise un titre de niveau page (h1), la page étant routée indépendamment', () => {
    const wrapper = mountPrivacyPolicyPage()

    expect(wrapper.find('h1').exists()).toBe(true)
  })

  it('rend chaque section de la politique sous forme de h2, sans saut de niveau après le h1', () => {
    const repository = new StaticPortfolioContentRepository()
    const privacyPolicy = repository.getPrivacyPolicyContent('fr')
    const wrapper = mountPrivacyPolicyPage()

    const h2Titles = wrapper.findAll('h2').map((h2) => h2.text())
    for (const section of privacyPolicy.sections) {
      expect(h2Titles).toContain(section.heading)
    }
  })

  it("ne présente aucune violation d'accessibilité", async () => {
    await expectNoAccessibilityViolation(mountPrivacyPolicyPage())
  })
})

/**
 * Connexions MCP (#653, Task 5) : la politique résume le registre des traitements (§3.4, §6, §8).
 * Les titres de section se lisent dans le catalogue ; les faits (durées, destinataires) sont
 * des expressions courtes sur le texte rendu de la section, car c'est leur énoncé qui compte.
 */
interface McpFacts {
  /** Titre attendu de la section des connexions MCP. */
  heading: RegExp
  /** Ce que la section nomme : compte, client, portée, dates, cause, empreinte, base légale. */
  data: RegExp[]
  /** Les durées de `app.mcp.lifetime.*`, de `revoked_connection_retention` et la purge. */
  durations: RegExp[]
  /** Les destinataires choisis par la personne, nommés dans la section des transferts. */
  recipients: RegExp[]
  /** L'ancienne phrase, qui ne doit plus figurer dans la section des transferts. */
  noTransferSentence: RegExp
  auditLog: RegExp[]
  lastUpdated: string
}

const MCP_FACTS: Record<Locale, McpFacts> = {
  fr: {
    heading: /^Connexions MCP$/,
    data: [
      /identifiant de votre compte/,
      /le client \(son identifiant public et son nom\)/,
      /portée accordée/,
      /dates d'octroi/,
      /cause de la révocation/,
      /seule leur empreinte est conservée, jamais leur valeur/,
      /exécution du service demandé/,
      /Mes connexions MCP/,
    ],
    durations: [
      /code d'autorisation, 10 minutes/,
      /jeton d'accès, 1 heure/,
      /jeton de rafraîchissement, 30 jours/,
      /30 jours sans usage/,
      /90 jours/,
      /autorisation abandonnée \(code jamais échangé\), 1 heure/,
      /conservée 6 mois/,
      /purge quotidienne/,
    ],
    recipients: [/client MCP/, /fournisseur d'IA/, /Anthropic/, /OpenAI/, /choisissez/],
    noTransferSentence: /Aucun transfert/i,
    auditLog: [/journal d'audit/, /lecture du corpus nominatif/],
    lastUpdated: '30 novembre 2026',
  },
  en: {
    heading: /^MCP connections$/,
    data: [
      /identifier of your account/,
      /the client \(its public identifier and its name\)/,
      /scope granted/,
      /dates of grant/,
      /cause of the revocation/,
      /only their fingerprint is kept, never their value/,
      /performance of the requested service/,
      /My MCP connections/,
    ],
    durations: [
      /authorization code, 10 minutes/,
      /access token, 1 hour/,
      /refresh token, 30 days/,
      /30 days without use/,
      /90 days/,
      /abandoned authorization \(code never exchanged\), 1 hour/,
      /kept for 6 months/,
      /daily purge/,
    ],
    recipients: [/MCP client/, /AI provider/, /Anthropic/, /OpenAI/, /choose/],
    noTransferSentence: /No data is transferred|No transfer/i,
    auditLog: [/audit log/, /reading of the nominative corpus/],
    lastUpdated: 'November 30, 2026',
  },
}

/**
 * Ce que la politique affirme sur les connexions MCP, d'après le registre (§3.4, §6, §8) :
 * le sujet de ces cas est la formulation, ils gardent donc des littéraux courts (#653).
 */
interface McpWording {
  /** Section des finalités et sa ligne « Adresse IP ». */
  purposesHeading: RegExp
  purposeMcp: string
  ipAddressCase: string
  /** Section des destinataires. */
  recipientsHeading: RegExp
  recipientsMcp: string
  /** Causes de révocation et suppression d'un client. */
  supersededCause: string
  clientRemoval: string
  /** Refus consignés au journal : l'ancien énoncé, le nouveau. */
  oldRefusal: string
  newRefusal: string
  /** Premier paragraphe de la section MCP : le client qu'il ne doit plus nommer. */
  notNamedClient: string
  /** Section des transferts : ce qu'elle ne dit plus, ce qu'elle dit. */
  oldTransferSentences: RegExp[]
  transferFacts: string[]
}

const MCP_WORDING: Record<Locale, McpWording> = {
  fr: {
    purposesHeading: /^Finalités/,
    purposeMcp: 'connecter votre client MCP',
    ipAddressCase: 'connexion d\'un client MCP',
    recipientsHeading: /^Destinataires$/,
    recipientsMcp: 'client MCP',
    supersededCause: 'un nouvel accord au même client',
    clientRemoval: 'le retrait d\'un client par l\'éditeur',
    oldRefusal: 'autorisation refusée',
    newRefusal: 'un code d\'autorisation ou un jeton de rafraîchissement refusés',
    notNamedClient: 'ChatGPT',
    // « deux services » : la liste des appels hors UE n'est pas close (la veille technique en fait d'autres).
    oldTransferSentences: [/ne transfère aucune donnée hors/, /deux services/],
    transferFacts: ['aucune donnée personnelle', 'claude.ai', 'chatgpt.com', 'veille technique'],
  },
  en: {
    purposesHeading: /^Purposes/,
    purposeMcp: 'connect your MCP client',
    ipAddressCase: 'MCP client connection',
    recipientsHeading: /^Recipients$/,
    recipientsMcp: 'MCP client',
    supersededCause: 'a new grant to the same client',
    clientRemoval: 'the publisher removing a client',
    oldRefusal: 'an authorization refused',
    newRefusal: 'an authorization code or refresh token refused',
    notNamedClient: 'ChatGPT',
    oldTransferSentences: [/transfers no data outside/, /two services/],
    transferFacts: ['no personal data', 'claude.ai', 'chatgpt.com', 'tech watch'],
  },
}

/** Le texte rendu de la section dont le h2 porte ce titre (ses paragraphes et sa liste). */
function renderedSectionText(wrapper: ReturnType<typeof mountPrivacyPolicyPage>, heading: string): string {
  const h2 = wrapper.findAll('h2').find((candidate) => candidate.text() === heading)
  expect(h2, `h2 « ${heading} » absent`).toBeDefined()

  return h2?.element.parentElement?.textContent ?? ''
}

describe.each(['fr', 'en'] as const)('PrivacyPolicyPage, connexions MCP (%s)', (locale) => {
  const facts = MCP_FACTS[locale]
  const privacyPolicy = new StaticPortfolioContentRepository().getPrivacyPolicyContent(locale)
  const wording = MCP_WORDING[locale]

  /** Le titre de la section que ce motif désigne, une seule dans le catalogue. */
  function headingMatching(pattern: RegExp): string {
    const headings = privacyPolicy.sections.map((section) => section.heading).filter((h) => pattern.test(h))
    expect(headings).toHaveLength(1)

    return headings[0]
  }

  /** La section des connexions MCP, repérée par son sigle dans le catalogue. */
  function mcpHeading(): string {
    const headings = privacyPolicy.sections.map((section) => section.heading).filter((h) => h.includes('MCP'))
    expect(headings).toHaveLength(1)

    return headings[0]
  }

  /** La section des transferts, repérée par son rang : la dernière de la politique. */
  function transfersHeading(): string {
    return privacyPolicy.sections[privacyPolicy.sections.length - 1].heading
  }

  it('affiche la date de dernière mise à jour de ce changement', () => {
    expect(mountPrivacyPolicyPage(locale).text()).toContain(privacyPolicy.lastUpdated)
    expect(privacyPolicy.lastUpdated).toContain(facts.lastUpdated)
  })

  it('décrit les connexions MCP dans une section à part', () => {
    const wrapper = mountPrivacyPolicyPage(locale)

    expect(mcpHeading()).toMatch(facts.heading)
    const text = renderedSectionText(wrapper, mcpHeading())
    for (const fact of facts.data) {
      expect(text).toMatch(fact)
    }
  })

  it('donne les durées de conservation des connexions', () => {
    const text = renderedSectionText(mountPrivacyPolicyPage(locale), mcpHeading())

    for (const duration of facts.durations) {
      expect(text).toMatch(duration)
    }
  })

  it("ne dit plus qu'aucune donnée ne quitte l'Union européenne", () => {
    const text = renderedSectionText(mountPrivacyPolicyPage(locale), transfersHeading())

    expect(text).not.toMatch(facts.noTransferSentence)
    for (const sentence of wording.oldTransferSentences) {
      expect(text).not.toMatch(sentence)
    }
    for (const recipient of facts.recipients) {
      expect(text).toMatch(recipient)
    }
    for (const fact of wording.transferFacts) {
      expect(text).toContain(fact)
    }
  })

  it('mentionne le journal d’audit des connexions', () => {
    const text = renderedSectionText(mountPrivacyPolicyPage(locale), mcpHeading())

    for (const fact of facts.auditLog) {
      expect(text).toMatch(fact)
    }
  })

  it('cite le remplacement par un nouvel accord parmi les causes de révocation', () => {
    const text = renderedSectionText(mountPrivacyPolicyPage(locale), mcpHeading())

    expect(text).toContain(wording.supersededCause)
  })

  it("dit que le retrait d'un client supprime ses connexions", () => {
    const text = renderedSectionText(mountPrivacyPolicyPage(locale), mcpHeading())

    expect(text).toContain(wording.clientRemoval)
  })

  it('ne présente pas un refus de consentement comme audité', () => {
    const text = renderedSectionText(mountPrivacyPolicyPage(locale), mcpHeading())

    expect(text).not.toContain(wording.oldRefusal)
    expect(text).toContain(wording.newRefusal)
  })

  it('nomme le client MCP parmi les destinataires', () => {
    const text = renderedSectionText(mountPrivacyPolicyPage(locale), headingMatching(wording.recipientsHeading))

    expect(text).toContain(wording.recipientsMcp)
  })

  it('range la connexion MCP parmi les finalités', () => {
    const wrapper = mountPrivacyPolicyPage(locale)
    const purposes = renderedSectionText(wrapper, headingMatching(wording.purposesHeading))
    const collected = privacyPolicy.sections.flatMap((section) => section.list ?? [])
    const ipAddressLine = collected.find((line) => line.startsWith(locale === 'fr' ? 'Adresse IP' : 'IP address'))

    expect(purposes).toContain(wording.purposeMcp)
    expect(ipAddressLine).toContain(wording.ipAddressCase)
  })

  it('ne cite pas ChatGPT parmi les clients du palier de confiance', () => {
    const section = privacyPolicy.sections.find((candidate) => candidate.heading === mcpHeading())

    expect(section?.paragraphs[0]).toBeDefined()
    expect(section?.paragraphs[0]).not.toContain(wording.notNamedClient)
  })
})
