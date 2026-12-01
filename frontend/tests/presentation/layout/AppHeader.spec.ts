/// <reference types="node" />
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { flushPromises, mount } from '@vue/test-utils'
import { createMemoryHistory, createRouter } from 'vue-router'
import { defineComponent } from 'vue'
import AppHeader from '../../../src/presentation/layout/AppHeader.vue'
import { createAppI18n } from '../../../src/presentation/i18n'
import { isSupportedLocale } from '../../../src/domain/portfolio/entities/Locale'
import { setUnsupportedLocale } from '../../support/unsupportedLocale'
import { AUTH_REPOSITORY, markBaseAccessGranted, markSessionExpired, useAuth } from '../../../src/application/auth/useAuth'
import { CV_REPOSITORY } from '../../../src/application/cv/useCvDownload'
import { BASE_ACCESS_REPOSITORY } from '../../../src/application/baseAccess/useBaseAccess'
import type { AuthRepository } from '../../../src/domain/auth/repositories/AuthRepository'
import type { BaseAccessRepository } from '../../../src/domain/baseAccess/repositories/BaseAccessRepository'
import { BaseAccessError } from '../../../src/domain/baseAccess/errors/BaseAccessError'
import { sessionFor } from '../../support/authSession'
import { accountMenuTexts } from '../../support/accountMenuTexts'
import { expectNoAccessibilityViolation } from '../../support/axe'
import type { AuthenticatedUser } from '../../../src/domain/auth/entities/AuthenticatedUser'
import type { CvRepository } from '../../../src/domain/cv/repositories/CvRepository'
import type { SiteIdentity } from '../../../src/domain/portfolio/entities/SiteIdentity'
import type { NavigationEntry } from '../../../src/domain/portfolio/entities/NavigationEntry'
import { router as appRouter } from '../../../src/presentation/router'
import fr from '../../../src/infrastructure/i18n/locales/fr.json'
import en from '../../../src/infrastructure/i18n/locales/en.json'

// Les textes que la barre rend, lus du catalogue : un libellé retouché ne fait pas rougir des dizaines de sites (#748, R219b).
// Les libellés des liens de navigation (« Parcours », « Retours d'expérience »…) restent littéraux : ce sont ceux des données
// `navigationLinks` ci-dessous, que le test passe à l'en-tête, non des clés du catalogue.
const MENU = accountMenuTexts('fr')
const MENU_EN = accountMenuTexts('en')

const siteIdentity: SiteIdentity = { brandName: 'CP-Ghostotof' }

const navigationLinks: readonly NavigationEntry[] = [
  { label: 'Accueil', to: '/fr', isEnabled: true },
  {
    label: 'Parcours',
    links: [
      { label: 'CV sans identité', to: '/fr/anonymous-cv', isEnabled: true },
      { label: 'Parcours technique', to: '/fr/experience', isEnabled: true },
    ],
  },
  {
    label: "Retours d'expérience",
    links: [
      { label: 'Études de cas', to: '/fr/case-studies', isEnabled: true },
      { label: 'Incidents', to: '/fr/incidents', isEnabled: true },
    ],
  },
  { label: 'À propos', to: '/fr/about', isEnabled: true },
  { label: 'Expériences', to: '/fr#experiences', isEnabled: false },
]

const StubPage = { template: '<div />' }

/**
 * La `meta` d'une route du routeur de l'application, lue telle quelle : le test de l'en-tête pose ainsi sur ses
 * routes factices ce que la production dit (`requiresAuth`), et non ce qu'il croit. Une route qui perdrait
 * `requiresAuth` fait rougir le test qui la nomme.
 */
function appMeta(name: string): Record<string, unknown> {
  return { ...appRouter.resolve({ name, params: { locale: 'fr' } }).meta }
}

function createStubAuthRepository(user: AuthenticatedUser | null): AuthRepository {
  return {
    login: vi.fn(async () => user ?? { username: 'jane', roles: ['ROLE_USER'] }),
    logout: vi.fn(async () => undefined),
    hasWriteToken: () => true,
    me: vi.fn(async () => sessionFor(user)),
  }
}

function createStubBaseAccessRepository(overrides: Partial<BaseAccessRepository> = {}): BaseAccessRepository {
  return {
    grant: vi.fn(async () => ({ expiresAt: null })),
    ...overrides,
  }
}

function createStubCvRepository(overrides: Partial<CvRepository> = {}): CvRepository {
  return {
    download: vi.fn(async () => ({ blob: new Blob(['%PDF-1.4'], { type: 'application/pdf' }), filename: 'cv.pdf' })),
    ...overrides,
  }
}

/**
 * L'état d'authentification est un singleton au niveau du module (partagé
 * entre AppHeader et LoginPage) : on le fixe explicitement avant chaque test
 * pour isoler les cas "connecté"/"non connecté" les uns des autres.
 */
async function primeAuthState(user: AuthenticatedUser | null): Promise<void> {
  const repository = createStubAuthRepository(user)
  const Probe = defineComponent({
    setup() {
      return { auth: useAuth() }
    },
    template: '<div />',
  })
  const wrapper = mount(Probe, { global: { provide: { [AUTH_REPOSITORY as symbol]: repository } } })
  await wrapper.vm.auth.checkAuth()
  wrapper.unmount()
}

/** Palier de base (ADR 0003 D6) : un jeton sans compte, donc pas d'utilisateur à fournir. */
async function primeBaseAccessState(): Promise<void> {
  await primeAuthState(null)
  markBaseAccessGranted()
}

/**
 * AppHeader dépend de Vue Router (RouterLink + route courante pour l'état actif) et
 * de vue-i18n (locale courante, aria-labels traduits) : on lui fournit de vraies
 * instances plutôt que des stubs, pour vérifier le comportement réel.
 */
async function mountHeader(
  initialPath = '/fr',
  authRepository?: AuthRepository,
  cvRepository?: CvRepository,
  baseAccessRepository?: BaseAccessRepository,
  i18nLocale: string = 'fr',
) {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: '/:locale(fr|en)', name: 'home', component: StubPage },
      { path: '/:locale(fr|en)/about', name: 'about', component: StubPage },
      { path: '/:locale(fr|en)/login', name: 'login', component: StubPage },
      { path: '/:locale(fr|en)/case-studies', name: 'case-studies', component: StubPage },
      { path: '/:locale(fr|en)/incidents', name: 'incidents', component: StubPage },
      { path: '/:locale(fr|en)/experience', name: 'experience', component: StubPage },
      { path: '/:locale(fr|en)/anonymous-cv', name: 'anonymous-cv', component: StubPage },
      { path: '/:locale(fr|en)/admin', name: 'admin-technologies', component: StubPage },
      { path: '/:locale(fr|en)/admin/case-studies', name: 'admin-case-studies', component: StubPage, meta: { requiresAuth: true } },
      { path: '/:locale(fr|en)/assistant', name: 'assistant', component: StubPage, meta: appMeta('assistant') },
      { path: '/:locale(fr|en)/mcp-connections', name: 'mcp-connections', component: StubPage, meta: appMeta('mcp-connections') },
      { path: '/:locale(fr|en)/oauth/consent', name: 'oauth-consent', component: StubPage, meta: appMeta('oauth-consent') },
      // Comme la page 404 de l'application : aucun segment `:locale`.
      { path: '/:pathMatch(.*)*', name: 'not-found', component: StubPage },
    ],
  })
  await router.push(initialPath)
  await router.isReady()

  // La locale i18n est synchronisée depuis l'URL par le garde du routeur
  // applicatif (presentation/router/index.ts), absent de ce routeur de test :
  // on la fixe donc explicitement quand un cas a besoin de l'anglais, ou d'une langue hors du site (`setUnsupportedLocale`).
  const i18n = createAppI18n()
  if (isSupportedLocale(i18nLocale)) {
    i18n.global.locale.value = i18nLocale
  } else {
    setUnsupportedLocale(i18n, i18nLocale)
  }

  // Rattaché au document : `isVisible()` d'un élément détaché répond toujours faux (jsdom), et les panneaux
  // fermés sont masqués par `v-show`, non retirés du DOM (#732) ; démonté à la fin du test (`setup.ts`).
  const wrapper = mount(AppHeader, {
    attachTo: document.body,
    props: { siteIdentity, navigationLinks },
    global: {
      plugins: [router, i18n],
      provide: {
        [AUTH_REPOSITORY as symbol]: authRepository ?? createStubAuthRepository(null),
        [CV_REPOSITORY as symbol]: cvRepository ?? createStubCvRepository(),
        [BASE_ACCESS_REPOSITORY as symbol]: baseAccessRepository ?? createStubBaseAccessRepository(),
      },
    },
  })
  await wrapper.vm.$nextTick()

  return { wrapper, router }
}

function findButton(wrapper: Awaited<ReturnType<typeof mountHeader>>['wrapper'], text: string) {
  return wrapper.findAll('button').find((button) => button.text() === text)
}

async function openAccountMenu(wrapper: Awaited<ReturnType<typeof mountHeader>>['wrapper']): Promise<void> {
  await wrapper.get('button[aria-controls="account-menu"]').trigger('click')
}

/**
 * Menu du compte à partir de 768 px (#650) : un vrai menu « disclosure », qui a
 * remplacé les actions à plat du palier de confiance. Son identifiant n'est pas
 * celui du menu mobile (`account-menu`) : les deux sont dans le DOM.
 */
const DESKTOP_TOGGLE = 'button[aria-controls="account-menu-desktop"]'

async function openDesktopAccountMenu(wrapper: Awaited<ReturnType<typeof mountHeader>>['wrapper']): Promise<void> {
  await wrapper.get(DESKTOP_TOGGLE).trigger('click')
}

/**
 * Ce qui répond au sélecteur dans l'en-tête, **visible** et hors du menu du compte desktop. Ce
 * menu est **masqué** fermé (`v-show`), non retiré du DOM (#650, R5a), comme le menu du compte
 * mobile, le menu mobile et les menus de groupe (#732) : « rien dans la barre » ne se lit donc
 * plus « rien dans le DOM », mais « rien de visible hors de lui ».
 */
function outsideDesktopMenu(wrapper: Awaited<ReturnType<typeof mountHeader>>['wrapper'], selector: string) {
  const menu = wrapper.find('#account-menu-desktop').element
  return visible(wrapper, selector).filter((found) => !menu?.contains(found.element))
}

/**
 * Les éléments trouvés qui sont **visibles**. Les panneaux de l'en-tête (menu mobile, menus de groupe,
 * menu du compte sous 768 px) sont masqués fermés (`v-show`, #732) : une recherche sans portée y
 * rencontre leurs doubles masqués, que `visible()` écarte.
 */
function visible(wrapper: Awaited<ReturnType<typeof mountHeader>>['wrapper'], selector: string) {
  return wrapper.findAll(selector).filter((found) => found.isVisible())
}

function desktopMenuItems(wrapper: Awaited<ReturnType<typeof mountHeader>>['wrapper']): string[] {
  return wrapper.get('#account-menu-desktop').findAll('a, button').map((item) => item.text())
}

/** Libellés des entrées du menu du compte, dans l'ordre (l'intitulé de palier n'en est pas une). */
function menuItems(wrapper: Awaited<ReturnType<typeof mountHeader>>['wrapper']): string[] {
  return wrapper.get('#account-menu').findAll('.dropdown-item').map((item) => item.text())
}

describe('AppHeader', () => {
  // WCAG 4.1.2 (#732) : un panneau fermé est masqué (`v-show`), jamais retiré du DOM, sinon son bouton
  // porte un `aria-controls` qui désigne un élément absent.
  // Les trois paliers de l'ADR 0003 (anonyme, base, confiance), puis l'administrateur : le palier de
  // base a sa propre branche dans le menu du compte, et s'amorce sans utilisateur.
  it.each<[string, () => Promise<void>]>([
    ['anonyme', () => primeAuthState(null)],
    ['palier de base', () => primeBaseAccessState()],
    ['palier de confiance', () => primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })],
    ['administrateur', () => primeAuthState({ username: 'jane', roles: ['ROLE_SUPER', 'ROLE_TRUSTED', 'ROLE_USER'] })],
  ])('%s : chaque aria-controls désigne un élément du DOM, menus fermés', async (_tier, prime) => {
    await prime()
    const { wrapper } = await mountHeader()

    const targets = wrapper.findAll('[aria-controls]').map((toggle) => toggle.attributes('aria-controls'))
    expect(targets.length).toBeGreaterThan(0)
    for (const id of targets) {
      expect(wrapper.find(`[id="${id}"]`).exists(), id).toBe(true)
      expect(wrapper.get(`[id="${id}"]`).isVisible(), id).toBe(false)
    }
  })

  it('affiche le nom de marque', async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader()

    expect(wrapper.text()).toContain('CP-Ghostotof')
  })

  it('non authentifié : affiche un lien de connexion à la place du CV', async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader()

    expect(wrapper.get('a[href="/fr/login"]').text()).toBe(MENU.login)
    expect(wrapper.text()).not.toContain(MENU.logout)
  })

  it('palier de confiance : le CV et la déconnexion sont dans le menu du compte, plus de lien de connexion', async () => {
    await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
    const { wrapper } = await mountHeader()

    expect(wrapper.find('a[href="/fr/login"]').exists()).toBe(false)
    // Plus d'action à plat dans la barre : tout est derrière « Mon compte » (masqué fermé).
    expect(wrapper.get('#account-menu-desktop').isVisible()).toBe(false)
    expect(outsideDesktopMenu(wrapper, 'button').map((button) => button.text())).not.toContain(MENU.downloadCv)
    expect(outsideDesktopMenu(wrapper, 'button').map((button) => button.text())).not.toContain(MENU.logout)

    await openDesktopAccountMenu(wrapper)

    expect(wrapper.get('#account-menu-desktop').text()).toContain(MENU.downloadCv)
    const logoutButton = wrapper.get('#account-menu-desktop').findAll('button').find((button) => MENU.logout === button.text())
    expect(logoutButton).toBeDefined()
  })

  it('palier de confiance : le clic sur le bouton CV télécharge le fichier via le repository', async () => {
    vi.stubGlobal('URL', { ...URL, createObjectURL: vi.fn(() => 'blob:mock'), revokeObjectURL: vi.fn() })
    await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
    const cvRepository = createStubCvRepository()
    const { wrapper } = await mountHeader('/fr', undefined, cvRepository)

    await openDesktopAccountMenu(wrapper)
    const downloadButton = wrapper.get('#account-menu-desktop').findAll('button').find((button) => button.text().includes(MENU.downloadCv))
    await downloadButton?.trigger('click')
    await wrapper.vm.$nextTick()

    expect(cvRepository.download).toHaveBeenCalled()
    expect(wrapper.find('[role="alert"]').exists()).toBe(false)

    vi.unstubAllGlobals()
  })

  it('palier de confiance : affiche un message si le téléchargement du CV échoue', async () => {
    vi.stubGlobal('URL', { ...URL, createObjectURL: vi.fn(() => 'blob:mock'), revokeObjectURL: vi.fn() })
    await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
    const cvRepository = createStubCvRepository({ download: vi.fn(async () => Promise.reject(new Error('unavailable'))) })
    const { wrapper } = await mountHeader('/fr', undefined, cvRepository)

    await openDesktopAccountMenu(wrapper)
    const downloadButton = wrapper.get('#account-menu-desktop').findAll('button').find((button) => button.text().includes(MENU.downloadCv))
    await downloadButton?.trigger('click')
    await wrapper.vm.$nextTick()

    expect(wrapper.get('[role="alert"]').text()).toBe(fr.common.downloadCvError)

    vi.unstubAllGlobals()
  })

  it('rend un lien navigable (RouterLink) pour chaque lien de navigation actif', async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader()

    const activeLink = wrapper.get('a[href="/fr/about"]')
    expect(activeLink.text()).toBe('À propos')
    expect(activeLink.attributes('aria-disabled')).toBe('false')
  })

  it('désactive les liens de navigation non activés (pas de href, aria-disabled)', async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader()

    const disabledLinks = wrapper.findAll('.nav-link-portfolio--disabled')
    const experiencesLink = disabledLinks.find((link) => link.text() === 'Expériences')

    expect(experiencesLink).toBeDefined()
    expect(experiencesLink?.attributes('href')).toBeUndefined()
    expect(experiencesLink?.attributes('aria-disabled')).toBe('true')
  })

  it('marque le lien Accueil comme actif sur la page d\'accueil', async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader('/fr')

    const homeLink = wrapper.get('nav a[href="/fr"]')
    expect(homeLink.classes()).toContain('nav-link-portfolio--active')
    expect(homeLink.attributes('aria-current')).toBe('page')
  })

  it("n'ajoute pas aria-current sur les liens de navigation inactifs", async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader('/fr')

    const aboutLink = wrapper.get('nav a[href="/fr/about"]')
    expect(aboutLink.attributes('aria-current')).toBeUndefined()
  })

  it('donne un aria-label distinct aux navigations desktop et mobile', async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader()

    const desktopNav = wrapper.get('nav.d-none.d-md-flex')
    expect(desktopNav.attributes('aria-label')).toBe(fr.common.mainNavigation)

    await wrapper.get('button[aria-controls="mobile-nav"]').trigger('click')
    const mobileNav = wrapper.get('#mobile-nav')
    expect(mobileNav.attributes('aria-label')).toBe(fr.common.mobileNavigation)
  })

  it('marque le lien À propos comme actif sur la page /fr/about', async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader('/fr/about')

    const aboutLink = wrapper.get('nav a[href="/fr/about"]')
    expect(aboutLink.classes()).toContain('nav-link-portfolio--active')

    const homeLink = wrapper.get('nav a[href="/fr"]')
    expect(homeLink.classes()).not.toContain('nav-link-portfolio--active')
  })

  it("le menu mobile est fermé par défaut puis s'ouvre au clic sur le bouton menu", async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader()

    expect(wrapper.get('#mobile-nav').isVisible()).toBe(false)

    await wrapper.get('button[aria-controls="mobile-nav"]').trigger('click')

    expect(wrapper.get('#mobile-nav').isVisible()).toBe(true)
  })

  it('le menu mobile se referme après un clic sur un lien', async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader()

    await wrapper.get('button[aria-controls="mobile-nav"]').trigger('click')
    expect(wrapper.get('#mobile-nav').isVisible()).toBe(true)

    await wrapper.get('#mobile-nav a[href="/fr/about"]').trigger('click')

    expect(wrapper.get('#mobile-nav').isVisible()).toBe(false)
  })

  /**
   * Pour ROLE_SUPER le téléchargement du CV vit dans le menu d'administration
   * (AdminLayout), pas dans l'en-tête : c'est le seul palier dont la barre de
   * droite débordait entre 1200 et 1399 px (mesure de l'issue #88), et le
   * propriétaire du site n'a pas besoin de son propre CV à chaque page.
   */
  it("ROLE_SUPER : affiche un lien Administration, et pas de bouton CV — il vit dans le menu d'administration", async () => {
    await primeAuthState({ username: 'super', roles: ['ROLE_SUPER', 'ROLE_USER'] })
    const { wrapper } = await mountHeader()
    await openDesktopAccountMenu(wrapper)

    expect(wrapper.get('#account-menu-desktop a[href="/fr/admin"]').text()).toBe(MENU.administration)
    expect(wrapper.text()).not.toContain(MENU.downloadCv)
    expect(wrapper.find(`button[aria-label="${MENU.downloadCv}"]`).exists()).toBe(false)
    expect(wrapper.get('#account-menu-desktop').findAll('button').map((button) => button.text())).toContain(MENU.logout)
  })

  it('palier de confiance sans ROLE_SUPER : pas de lien Administration', async () => {
    await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
    const { wrapper } = await mountHeader()

    expect(wrapper.find('a[href="/fr/admin"]').exists()).toBe(false)
  })

  /**
   * Issue #70 : neuf entrées ne tenaient plus sur une ligne, les contenus
   * « matière » sont passés dans un menu déroulant, même mécanique que le menu
   * « Contenu » d'AdminLayout (pas de JS Bootstrap). Issue #88 : ce groupe
   * unique est devenu deux groupes homogènes, « Parcours » et « Retours
   * d'expérience » — le second disclosure doit se comporter exactement comme
   * le premier, et un seul est ouvert à la fois.
   */
  describe("groupes de navigation « Parcours » et « Retours d'expérience » (#70, #88)", () => {
    type Wrapper = Awaited<ReturnType<typeof mountHeader>>['wrapper']

    function groupToggles(wrapper: Wrapper) {
      return wrapper.findAll('nav.d-md-flex button[aria-haspopup="true"]')
    }

    function groupToggle(wrapper: Wrapper, label: string) {
      const toggle = groupToggles(wrapper).find((button) => button.text() === label)
      if (undefined === toggle) {
        throw new Error(`Aucun groupe « ${label} » dans la navigation desktop`)
      }
      return toggle
    }

    it('rend les deux groupes, fermés par défaut, chacun avec son propre menu (aria-controls distinct)', async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      expect(groupToggles(wrapper).map((button) => button.text())).toEqual(['Parcours', "Retours d'expérience"])
      for (const toggle of groupToggles(wrapper)) {
        expect(toggle.attributes('aria-expanded')).toBe('false')
      }
      const menuIds = groupToggles(wrapper).map((button) => button.attributes('aria-controls'))
      expect(new Set(menuIds).size).toBe(2)
      // Les menus fermés sont masqués, non retirés du DOM (#732) : on les lit non visibles.
      for (const menuId of menuIds) {
        expect(wrapper.get(`#${menuId}`).isVisible(), String(menuId)).toBe(false)
      }
      expect(visible(wrapper, 'nav.d-md-flex a[href="/fr/experience"]')).toHaveLength(0)
      expect(visible(wrapper, 'nav.d-md-flex a[href="/fr/incidents"]')).toHaveLength(0)
    })

    it("s'ouvre au clic et liste ses liens dans l'ordre, sans changer les URL", async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      await groupToggle(wrapper, "Retours d'expérience").trigger('click')

      const toggle = groupToggle(wrapper, "Retours d'expérience")
      expect(toggle.attributes('aria-expanded')).toBe('true')
      const menu = wrapper.get(`#${toggle.attributes('aria-controls')}`)
      expect(menu.findAll('a').map((a) => [a.text(), a.attributes('href')])).toEqual([
        ['Études de cas', '/fr/case-studies'],
        ['Incidents', '/fr/incidents'],
      ])
    })

    it("ouvrir un groupe referme l'autre : un seul menu déroulant à la fois", async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      await groupToggle(wrapper, 'Parcours').trigger('click')
      expect(groupToggle(wrapper, 'Parcours').attributes('aria-expanded')).toBe('true')
      expect(visible(wrapper, 'nav.d-md-flex a[href="/fr/anonymous-cv"]')).toHaveLength(1)

      await groupToggle(wrapper, "Retours d'expérience").trigger('click')
      expect(groupToggle(wrapper, 'Parcours').attributes('aria-expanded')).toBe('false')
      expect(groupToggle(wrapper, "Retours d'expérience").attributes('aria-expanded')).toBe('true')
      expect(visible(wrapper, 'nav.d-md-flex a[href="/fr/anonymous-cv"]')).toHaveLength(0)
      expect(visible(wrapper, 'nav.d-md-flex a[href="/fr/incidents"]')).toHaveLength(1)
    })

    it('se referme au clic sur un lien, à la touche Échap et au clic en dehors', async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()
      wrapper.element.ownerDocument.body.appendChild(wrapper.element)

      await groupToggle(wrapper, "Retours d'expérience").trigger('click')
      await wrapper.get('nav.d-md-flex a[href="/fr/incidents"]').trigger('click')
      expect(groupToggle(wrapper, "Retours d'expérience").attributes('aria-expanded')).toBe('false')

      await groupToggle(wrapper, 'Parcours').trigger('click')
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }))
      await wrapper.vm.$nextTick()
      expect(groupToggle(wrapper, 'Parcours').attributes('aria-expanded')).toBe('false')

      await groupToggle(wrapper, 'Parcours').trigger('click')
      document.body.dispatchEvent(new MouseEvent('click', { bubbles: true }))
      await wrapper.vm.$nextTick()
      expect(groupToggle(wrapper, 'Parcours').attributes('aria-expanded')).toBe('false')

      wrapper.unmount()
    })

    it("seul le groupe dont un lien correspond à la route hérite de l'état actif", async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader('/fr/incidents')

      expect(groupToggle(wrapper, "Retours d'expérience").classes()).toContain('nav-link-portfolio--active')
      expect(groupToggle(wrapper, 'Parcours').classes()).not.toContain('nav-link-portfolio--active')
      expect(wrapper.get('nav.d-md-flex a[href="/fr"]').classes()).not.toContain('nav-link-portfolio--active')

      await groupToggle(wrapper, "Retours d'expérience").trigger('click')
      expect(wrapper.get('nav.d-md-flex a[href="/fr/incidents"]').attributes('aria-current')).toBe('page')
      expect(wrapper.get('nav.d-md-flex a[href="/fr/case-studies"]').attributes('aria-current')).toBeUndefined()
    })

    it("le groupe « Parcours » est actif sur le CV sans identité, pas l'autre", async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader('/fr/anonymous-cv')

      expect(groupToggle(wrapper, 'Parcours').classes()).toContain('nav-link-portfolio--active')
      expect(groupToggle(wrapper, "Retours d'expérience").classes()).not.toContain('nav-link-portfolio--active')
    })

    it('sur mobile, les groupes se déplient à plat : un intitulé puis ses liens, qui referment le menu', async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      await wrapper.get('button[aria-controls="mobile-nav"]').trigger('click')
      const mobileNav = wrapper.get('#mobile-nav')
      expect(mobileNav.text()).toContain('Parcours')
      expect(mobileNav.text()).toContain("Retours d'expérience")
      expect(mobileNav.find('button[aria-haspopup="true"]').exists()).toBe(false)
      expect(mobileNav.findAll('a').map((a) => a.attributes('href'))).toEqual([
        '/fr',
        '/fr/anonymous-cv',
        '/fr/experience',
        '/fr/case-studies',
        '/fr/incidents',
        '/fr/about',
      ])

      await mobileNav.get('a[href="/fr/case-studies"]').trigger('click')
      expect(wrapper.get('#mobile-nav').isVisible()).toBe(false)
    })

    it("menu ouvert : aucune violation d'accessibilité détectable, avec deux disclosures", async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      await groupToggle(wrapper, "Retours d'expérience").trigger('click')

      await expectNoAccessibilityViolation(wrapper)
    })
  })

  // Sp18-2 : une langue d'interface que le site ne porte pas (`de`) n'atteint aucune adresse.
  it.each([
    ['/en', 'en'],
    ['/frogs', 'fr'],
  ])('sous une langue hors du site, sur %s, l’accueil et la connexion sont en `%s`, aucun `/de/` (#748, R227)', async (path, expected) => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader(path, undefined, undefined, undefined, 'de')

    const hrefs = wrapper.findAll('a[href^="/"]').map((link) => link.attributes('href'))
    expect(hrefs).toEqual(expect.arrayContaining([`/${expected}`, `/${expected}/login`]))
    expect(hrefs.filter((href) => href?.startsWith('/de'))).toEqual([])
  })

  it('rend un sélecteur de langue avec FR et EN', async () => {
    await primeAuthState(null)
    const { wrapper } = await mountHeader()

    expect(wrapper.text()).toContain('FR')
    expect(wrapper.text()).toContain('EN')
  })

  describe('trois paliers (ADR 0003 D1)', () => {
    it('anonyme : propose le CTA « Accès instantané » à côté du lien de connexion, sans badge', async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      expect(findButton(wrapper, fr.common.instantAccess)).toBeDefined()
      expect(wrapper.find('a[href="/fr/login"]').exists()).toBe(true)
      expect(wrapper.text()).not.toContain(fr.common.baseAccessBadge)
    })

    it('anonyme : le CTA obtient l\'accès, l\'en-tête passe au palier de base et mène aux études de cas', async () => {
      await primeAuthState(null)
      const baseAccessRepository = createStubBaseAccessRepository()
      const { wrapper, router } = await mountHeader('/fr/about', undefined, undefined, baseAccessRepository)

      await findButton(wrapper, fr.common.instantAccess)?.trigger('click')
      await flushPromises()

      expect(baseAccessRepository.grant).toHaveBeenCalled()
      expect(wrapper.text()).toContain(fr.common.baseAccessBadge)
      expect(findButton(wrapper, fr.common.instantAccess)).toBeUndefined()
      expect(router.currentRoute.value.path).toBe('/fr/case-studies')
    })

    it('anonyme : un 429 sur le CTA affiche le message de limite de débit, l\'état reste anonyme', async () => {
      await primeAuthState(null)
      const baseAccessRepository = createStubBaseAccessRepository({
        grant: vi.fn(async () => Promise.reject(new BaseAccessError('rate-limited', 'Too many attempts'))),
      })
      const { wrapper, router } = await mountHeader('/fr', undefined, undefined, baseAccessRepository)

      await findButton(wrapper, fr.common.instantAccess)?.trigger('click')
      await flushPromises()

      expect(wrapper.get('[role="alert"]').text()).toBe(fr.common.instantAccessRateLimited)
      expect(findButton(wrapper, fr.common.instantAccess)).toBeDefined()
      expect(router.currentRoute.value.path).toBe('/fr')
    })

    it('anonyme : un autre échec sur le CTA affiche un message générique, jamais une erreur muette', async () => {
      await primeAuthState(null)
      const baseAccessRepository = createStubBaseAccessRepository({
        grant: vi.fn(async () => Promise.reject(new BaseAccessError('unknown', 'boom'))),
      })
      const { wrapper } = await mountHeader('/fr', undefined, undefined, baseAccessRepository)

      await findButton(wrapper, fr.common.instantAccess)?.trigger('click')
      await flushPromises()

      expect(wrapper.get('[role="alert"]').text()).toBe(fr.common.instantAccessError)
    })

    it('palier de base : badge « Accès de base », lien de connexion conservé, ni CTA, ni CV, ni déconnexion', async () => {
      await primeBaseAccessState()
      const { wrapper } = await mountHeader()

      expect(wrapper.text()).toContain(fr.common.baseAccessBadge)
      expect(wrapper.find('a[href="/fr/login"]').exists()).toBe(true)
      expect(findButton(wrapper, fr.common.instantAccess)).toBeUndefined()
      expect(wrapper.text()).not.toContain(MENU.downloadCv)
      expect(wrapper.text()).not.toContain(MENU.logout)
      expect(wrapper.find('a[href="/fr/admin"]').exists()).toBe(false)
    })

    // Task 13 (#65) : sortir du palier de base avant l'expiration du jeton
    // (15 min, D6), sur un ordinateur partagé notamment. Ce n'est pas une
    // « déconnexion » — il n'y a jamais eu de connexion — d'où un libellé
    // distinct, mais la mécanique est celle de logout() (POST /api/logout
    // expire le cookie sans regarder le type de porteur).
    it('palier de base : propose « Terminer cet accès », distinct de la déconnexion des comptes', async () => {
      await primeBaseAccessState()
      const { wrapper } = await mountHeader()

      expect(findButton(wrapper, MENU.endBaseAccess)).toBeDefined()
      expect(findButton(wrapper, MENU.logout)).toBeUndefined()
    })

    it('palier de base : « Terminer cet accès » expire le jeton, l\'état retombe à anonyme et mène à l\'accueil', async () => {
      await primeBaseAccessState()
      const authRepository = createStubAuthRepository(null)
      const { wrapper, router } = await mountHeader('/fr/case-studies', authRepository)

      await findButton(wrapper, MENU.endBaseAccess)?.trigger('click')
      await flushPromises()

      expect(authRepository.logout).toHaveBeenCalledOnce()
      expect(wrapper.text()).not.toContain(fr.common.baseAccessBadge)
      expect(findButton(wrapper, MENU.endBaseAccess)).toBeUndefined()
      expect(findButton(wrapper, fr.common.instantAccess)).toBeDefined()
      expect(router.currentRoute.value.path).toBe('/fr')
    })

    it('anonyme comme au palier de confiance : pas de « Terminer cet accès » (les comptes gardent « Déconnexion »)', async () => {
      await primeAuthState(null)
      expect(findButton((await mountHeader()).wrapper, MENU.endBaseAccess)).toBeUndefined()

      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()
      expect(findButton(wrapper, MENU.endBaseAccess)).toBeUndefined()
      await openDesktopAccountMenu(wrapper)
      expect(findButton(wrapper, MENU.logout)).toBeDefined()
    })

    it('en anglais : le libellé est « End this access », pas « Logout »', async () => {
      await primeBaseAccessState()
      const { wrapper } = await mountHeader('/en', undefined, undefined, undefined, 'en')

      expect(findButton(wrapper, MENU_EN.endBaseAccess)).toBeDefined()
      expect(findButton(wrapper, MENU_EN.logout)).toBeUndefined()
    })

    it('palier de confiance : ni CTA, ni badge (rien ne change pour ROLE_SUPER non plus)', async () => {
      await primeAuthState({ username: 'super', roles: ['ROLE_SUPER', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      expect(findButton(wrapper, fr.common.instantAccess)).toBeUndefined()
      expect(wrapper.text()).not.toContain(fr.common.baseAccessBadge)
      await openDesktopAccountMenu(wrapper)
      expect(wrapper.get('#account-menu-desktop a[href="/fr/admin"]').text()).toBe(MENU.administration)
    })

    it('anonyme comme au palier de base : aucune violation d\'accessibilité détectable (CTA icône seule nommé)', async () => {
      await primeAuthState(null)
      const anonymous = (await mountHeader()).wrapper
      await expectNoAccessibilityViolation(anonymous)
      // Les en-têtes sont rattachés au document (#732) : le premier est démonté avant le second, sans quoi
      // axe verrait deux repères `banner`.
      anonymous.unmount()

      await primeBaseAccessState()
      await expectNoAccessibilityViolation((await mountHeader()).wrapper)
    })
  })

  /**
   * Session finie (#748, constat 16). Pendant qu'une page protégée est ouverte avec une saisie, « Connexion » dans
   * l'en-tête naviguait dans l'onglet courant (la saisie perdue) et « Accès instantané » remplaçait le cookie puis
   * menait aux études de cas : l'en-tête devient le même lien que le bandeau, dans un nouvel onglet.
   */
  describe('session finie sur une page protégée (#748)', () => {
    const PROTECTED = '/fr/admin/case-studies'

    // `sessionEnded` est un état partagé du module : un compte appliqué l'abaisse, pour ne pas fuir d'un test à l'autre.
    afterEach(async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
    })

    async function mountEnded(path: string, locale: 'fr' | 'en' = 'fr') {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const mounted = await mountHeader(path, undefined, undefined, undefined, locale)
      markSessionExpired()
      await flushPromises()

      return mounted
    }

    it("« Connexion » ouvre un nouvel onglet qui ramène ici", async () => {
      const { wrapper } = await mountEnded(PROTECTED)

      const link = wrapper.get('a[href*="/login"]')
      expect(link.attributes('href')).toBe('/fr/login?redirect=/fr/admin/case-studies&expired=1')
      expect(link.attributes('target')).toBe('_blank')
      expect(link.attributes('rel')).toBe('noopener')
      expect(link.text()).toContain(fr.common.opensInNewTab)
      expect(link.find('svg[aria-hidden="true"]').exists()).toBe(true)
    })

    // CR7 (#748, R8) : « Connexion » en nouvel onglet vaut sur toute route `requiresAuth`, pas seulement le backoffice.
    // La `meta` vient du routeur de l'application : une route qui perd `requiresAuth` fait rougir son cas.
    it.each([
      ['assistant', '/fr/assistant'],
      ['mcp-connections', '/fr/mcp-connections'],
    ])('%s : session finie, « Connexion » ouvre un nouvel onglet qui ramène ici', async (_name, path) => {
      const { wrapper } = await mountEnded(path)

      const link = wrapper.get('a[href*="/login"]')
      expect(link.attributes('href')).toBe(`/fr/login?redirect=${path}&expired=1`)
      expect(link.attributes('target')).toBe('_blank')
      expect(link.attributes('rel')).toBe('noopener')
      expect(link.text()).toContain(fr.common.opensInNewTab)
      expect(findButton(wrapper, fr.common.instantAccess)).toBeUndefined()
    })

    // F7 (#748, R16) : le consentement est une étape d'un flux OAuth qui finit par `location.replace` vers le client ;
    // « Connexion » de l'en-tête y reste dans l'onglet, comme les liens du corps de la page. La route le dit par
    // `meta.signInInSameTab`, prise du routeur de l'application.
    it("oauth-consent : session finie, « Connexion » reste dans l'onglet, sans texte caché ni icône, et ramène ici", async () => {
      const { wrapper } = await mountEnded('/fr/oauth/consent')

      const link = wrapper.get('a[href*="/login"]')
      expect(link.attributes('href')).toBe('/fr/login?redirect=/fr/oauth/consent&expired=1')
      expect(link.attributes('target')).toBeUndefined()
      expect(link.attributes('rel')).toBeUndefined()
      expect(link.text()).toBe(MENU.login)
      expect(link.find('svg').exists()).toBe(false)
      expect(findButton(wrapper, fr.common.instantAccess)).toBeUndefined()
    })

    it("la relecture de la session au retour ne retire pas le groupe de droite de l'en-tête (pas de clignotement)", async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      let settle: (value: ReturnType<typeof sessionFor>) => void = () => undefined
      const pending = new Promise<ReturnType<typeof sessionFor>>((resolve) => {
        settle = resolve
      })
      const repository: AuthRepository = { ...createStubAuthRepository(null), me: vi.fn(() => pending) }
      const { wrapper } = await mountHeader(PROTECTED, repository)
      markSessionExpired()
      await flushPromises()
      expect(wrapper.find('a[href*="/login"]').exists()).toBe(true)

      let recheck: Promise<void> = Promise.resolve()
      const Probe = defineComponent({
        setup() {
          recheck = useAuth().recheckEndedSession()
          return () => null
        },
      })
      mount(Probe, { global: { provide: { [AUTH_REPOSITORY as symbol]: repository } } })
      await flushPromises()

      // La relecture est en vol : le groupe de droite est toujours là.
      expect(repository.me).toHaveBeenCalledTimes(1)
      expect(wrapper.find('a[href*="/login"]').exists()).toBe(true)

      settle(sessionFor(null))
      await recheck
    })

    it("pas d'« Accès instantané » : il remplacerait le cookie et mènerait ailleurs que la saisie", async () => {
      const { wrapper } = await mountEnded(PROTECTED)

      expect(findButton(wrapper, fr.common.instantAccess)).toBeUndefined()
      expect(wrapper.find(`button[aria-label="${fr.common.instantAccess}"]`).exists()).toBe(false)
    })

    it('en anglais : le lien dit « opens in a new tab » et porte la locale', async () => {
      const { wrapper } = await mountEnded('/en/admin/case-studies', 'en')

      const link = wrapper.get('a[href*="/login"]')
      expect(link.attributes('href')).toBe('/en/login?redirect=/en/admin/case-studies&expired=1')
      expect(link.text()).toContain(en.common.opensInNewTab)
    })

    it('session finie sur une page publique : la connexion habituelle, et le CTA reste', async () => {
      const { wrapper } = await mountEnded('/fr/about')

      const link = wrapper.get('a[href="/fr/login"]')
      expect(link.attributes('target')).toBeUndefined()
      expect(findButton(wrapper, fr.common.instantAccess)).toBeDefined()
    })

    it('session active sur une page protégée : rien ne change', async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader(PROTECTED)

      expect(wrapper.get('a[href="/fr/login"]').attributes('target')).toBeUndefined()
      expect(findButton(wrapper, fr.common.instantAccess)).toBeDefined()
    })

    it("aucune violation d'accessibilité détectable", async () => {
      const { wrapper } = await mountEnded(PROTECTED)

      await expectNoAccessibilityViolation(wrapper)
    })
  })

  /**
   * L'en-tête à 320 px (#748, constat 6). Mesures du ticket : le groupe de droite seul demandait 331 px au palier de
   * confiance, 389 px en anonyme et en EN, pour 301 px utiles. Décision de l'auteur : la marque cède, ses actions non.
   * jsdom ne calcule pas la mise en page : on épingle les classes et le CSS scopé (lu par `node:fs`, Vitest vide les imports
   * CSS), la mesure réelle à 320 px étant faite au navigateur.
   */
  describe('en-tête à 320 px (#748)', () => {
    const source = readFileSync(resolve(import.meta.dirname, '../../../src/presentation/layout/AppHeader.vue'), 'utf8')

    // `sessionEnded` est un état partagé du module : un compte appliqué l'abaisse, pour ne pas fuir d'un test à l'autre.
    afterEach(async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
    })

    it('la marque cède la place aux actions : son libellé se tronque, les actions ne rétrécissent pas', async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      const brand = wrapper.get('a.brand-link')
      const label = brand.get('span.text-truncate')
      expect(label.text()).toBe('CP-Ghostotof')
      expect(wrapper.get('header .container-xl > div.flex-shrink-0').find('button, a').exists()).toBe(true)
      // `min-width: 0` sur le lien : sans lui, un élément flex ne descend pas sous la largeur de son contenu.
      expect(/\.brand-link\s*\{[^}]*min-width:\s*0[;\s}]/.test(source)).toBe(true)
    })

    it("le nom accessible du lien d'accueil reste la marque entière", async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      const brand = wrapper.get('a.brand-link')
      // Le glyphe du logo est décoratif ; le nom vient du libellé entier, que la troncature ne fait que couper
      // à l'écran. Ni aria-label ni title ne le remplacent.
      expect(brand.get('[aria-hidden="true"]').text()).toBe('</>')
      expect(brand.get('span.text-truncate').text()).toBe('CP-Ghostotof')
      expect(brand.attributes('aria-label')).toBeUndefined()
    })

    it('session finie sur une page protégée : la marque se tronque aussi, le lien « Connexion » ne rétrécit pas', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader('/fr/admin/case-studies')
      markSessionExpired()
      await flushPromises()

      expect(wrapper.get('a.brand-link span.text-truncate').text()).toBe('CP-Ghostotof')
      expect(wrapper.get('header .container-xl > div.flex-shrink-0').find('a[target="_blank"]').exists()).toBe(true)
    })
  })

  describe('lien « Assistant » (#265)', () => {
    const TARGET = 'a[href="/fr/assistant"]'

    it('anonyme : aucun lien vers l\'assistant', async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      expect(wrapper.find(TARGET).exists()).toBe(false)
    })

    it('palier de base : aucun lien vers l\'assistant', async () => {
      await primeBaseAccessState()
      const { wrapper } = await mountHeader()

      expect(wrapper.find(TARGET).exists()).toBe(false)
    })

    it('palier de confiance : une entrée du menu du compte, à partir de 768 px comme en dessous', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      // Plus de lien à plat dans la barre ; celui du menu desktop est masqué tant qu'il est fermé.
      expect(outsideDesktopMenu(wrapper, TARGET)).toHaveLength(0)
      expect(wrapper.get('#account-menu-desktop').find(TARGET).isVisible()).toBe(false)

      await openDesktopAccountMenu(wrapper)
      expect(wrapper.get('#account-menu-desktop').find(TARGET).text()).toBe(MENU.assistant)

      await openAccountMenu(wrapper)
      expect(wrapper.get('#account-menu').find(TARGET).text()).toBe(MENU.assistant)
    })

    it('super-admin : le lien est présent aussi, contrairement au bouton CV', async () => {
      await primeAuthState({ username: 'super', roles: ['ROLE_SUPER', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      expect(outsideDesktopMenu(wrapper, TARGET)).toHaveLength(0)
      await openDesktopAccountMenu(wrapper)
      expect(visible(wrapper, TARGET)).toHaveLength(1)
      await openAccountMenu(wrapper)
      // Un seul menu ouvert à la fois : les deux liens sont dans le DOM, celui du menu mobile est le visible.
      expect(wrapper.findAll(TARGET)).toHaveLength(2)
      expect(visible(wrapper, TARGET)).toHaveLength(1)
      expect(wrapper.get('#account-menu').get(TARGET).isVisible()).toBe(true)
    })

    it('la session expire : les liens disparaissent', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()
      await openDesktopAccountMenu(wrapper)
      expect(visible(wrapper, TARGET)).toHaveLength(1)

      markSessionExpired()
      await flushPromises()

      expect(wrapper.find(TARGET).exists()).toBe(false)
    })
  })

  /**
   * Sous 768 px (là où la navigation passe déjà dans le menu mobile), les
   * actions d'un palier connecté se replient dans un seul menu « compte » :
   * avec le lien Assistant (#265), l'en-tête d'un super-admin débordait de
   * 74 px à 360 px de large, même réduit à des icônes.
   */
  describe('menu du compte sous 768 px', () => {
    const TOGGLE = 'button[aria-controls="account-menu"]'

    it('anonyme : pas de menu du compte', async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      expect(wrapper.find(TOGGLE).exists()).toBe(false)
    })

    it('le bouton est nommé, masqué à partir de 768 px, et fermé par défaut', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      const toggle = wrapper.get(TOGGLE)
      expect(toggle.attributes('aria-label')).toBe(MENU.accountMenu)
      expect(toggle.attributes('aria-haspopup')).toBe('true')
      expect(toggle.attributes('aria-expanded')).toBe('false')
      expect(toggle.get('svg').attributes('aria-hidden')).toBe('true')
      expect(toggle.element.closest('.d-md-none')).not.toBeNull()
      // Le menu que le bouton désigne est dans le DOM (aria-controls valide, #732), masqué.
      expect(wrapper.get('#account-menu').isVisible()).toBe(false)
    })

    it('palier de confiance : Assistant, CV, Mes connexions MCP et Déconnexion ; la barre n\'a plus de bouton à plat', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      expect(outsideDesktopMenu(wrapper, 'button').map((button) => button.text())).not.toContain(MENU.logout)
      await openAccountMenu(wrapper)

      expect(wrapper.get(TOGGLE).attributes('aria-expanded')).toBe('true')
      expect(menuItems(wrapper)).toEqual([MENU.assistant, MENU.downloadCv, MENU.mcpConnections, MENU.logout])
    })

    it('super-admin : Assistant, Administration, Mes connexions MCP et Déconnexion, pas de CV', async () => {
      await primeAuthState({ username: 'super', roles: ['ROLE_SUPER', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      expect(outsideDesktopMenu(wrapper, 'a[href="/fr/admin"]')).toHaveLength(0)
      await openAccountMenu(wrapper)

      expect(menuItems(wrapper)).toEqual([MENU.assistant, MENU.administration, MENU.mcpConnections, MENU.logout])
    })

    it('palier de base : l\'intitulé du palier, « Terminer cet accès » et la connexion', async () => {
      await primeBaseAccessState()
      const { wrapper } = await mountHeader()

      expect(wrapper.get('.badge').classes()).toEqual(expect.arrayContaining(['d-none', 'd-md-inline-flex']))
      await openAccountMenu(wrapper)

      expect(wrapper.get('#account-menu .dropdown-header').text()).toBe(fr.common.baseAccessBadge)
      expect(menuItems(wrapper)).toEqual([MENU.endBaseAccess, MENU.login])
    })

    it('« Déconnexion » du menu déconnecte et referme le menu', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const authRepository = createStubAuthRepository({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader('/fr', authRepository)

      await openAccountMenu(wrapper)
      const logout = wrapper.get('#account-menu').findAll('button').find((button) => MENU.logout === button.text())
      await logout?.trigger('click')
      await flushPromises()

      expect(authRepository.logout).toHaveBeenCalledOnce()
      expect(wrapper.find('#account-menu').exists()).toBe(false)
    })

    it("une déconnexion refusée par le serveur mène à la page de login : un nouveau login remplace les cookies (issue #455)", async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const authRepository = createStubAuthRepository({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      authRepository.logout = vi.fn(async () => {
        throw new Error('Logout failed with status 403')
      })
      const { wrapper, router } = await mountHeader('/fr', authRepository)

      await openAccountMenu(wrapper)
      const logout = wrapper.get('#account-menu').findAll('button').find((button) => MENU.logout === button.text())
      await logout?.trigger('click')
      await flushPromises()

      expect(router.currentRoute.value.name).toBe('login')
    })

    it('Échap referme le menu', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      await openAccountMenu(wrapper)
      expect(wrapper.get('#account-menu').isVisible()).toBe(true)
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }))
      await flushPromises()

      expect(wrapper.get('#account-menu').isVisible()).toBe(false)
    })
  })

  /**
   * « Mes connexions MCP » (#650) et le menu du compte à partir de 768 px.
   * Avant, la barre alignait Assistant, Administration (ou CV) et Déconnexion :
   * ces actions sont maintenant derrière un seul bouton « Mon compte ». Largeur
   * en moins, donc, à 768 px comme à 1024 px (le précédent du débordement est
   * #265) ; le lien vers les connexions n'est proposé qu'au palier de confiance.
   */
  describe('menu du compte à partir de 768 px et « Mes connexions MCP » (#650)', () => {
    const LINK = 'a[href="/fr/mcp-connections"]'

    it('anonyme : ni menu du compte, ni lien', async () => {
      await primeAuthState(null)
      const { wrapper } = await mountHeader()

      expect(wrapper.find(DESKTOP_TOGGLE).exists()).toBe(false)
      expect(wrapper.find(LINK).exists()).toBe(false)
    })

    it('palier de base : ni menu du compte à partir de 768 px, ni lien, ni dans le menu mobile', async () => {
      await primeBaseAccessState()
      const { wrapper } = await mountHeader()

      expect(wrapper.find(DESKTOP_TOGGLE).exists()).toBe(false)
      // « Terminer cet accès » et « Connexion » restent à plat : il n'y a pas de compte à ranger.
      expect(findButton(wrapper, MENU.endBaseAccess)?.classes()).toEqual(expect.arrayContaining(['d-none', 'd-md-inline-flex']))
      await openAccountMenu(wrapper)
      expect(wrapper.find(LINK).exists()).toBe(false)
    })

    it('palier de confiance : le bouton est masqué sous 768 px (le menu mobile prend le relais) et fermé par défaut', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      const toggle = wrapper.get(DESKTOP_TOGGLE)
      expect(toggle.text()).toBe(MENU.myAccount)
      expect(toggle.attributes('aria-expanded')).toBe('false')
      // La classe est posée sur la racine du composant, qui contient le bouton.
      expect(toggle.element.closest('.d-none.d-md-block')).not.toBeNull()
      // La liste que le bouton désigne est dans le DOM (aria-controls valide), masquée.
      expect(wrapper.get('#account-menu-desktop').isVisible()).toBe(false)
      expect(outsideDesktopMenu(wrapper, LINK)).toHaveLength(0)
    })

    it('palier de confiance : le lien est dans le menu du compte à partir de 768 px et dans le menu mobile', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      await openDesktopAccountMenu(wrapper)
      expect(wrapper.get('#account-menu-desktop').get(LINK).text()).toBe(MENU.mcpConnections)
      expect(desktopMenuItems(wrapper)).toEqual([MENU.assistant, MENU.downloadCv, MENU.mcpConnections, MENU.logout])

      await openAccountMenu(wrapper)
      expect(wrapper.get('#account-menu').get(LINK).text()).toBe(MENU.mcpConnections)
    })

    it('ROLE_SUPER : le lien est présent aussi, aux deux endroits', async () => {
      await primeAuthState({ username: 'super', roles: ['ROLE_SUPER', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      await openDesktopAccountMenu(wrapper)
      expect(desktopMenuItems(wrapper)).toEqual([MENU.assistant, MENU.administration, MENU.mcpConnections, MENU.logout])
      await openAccountMenu(wrapper)
      expect(wrapper.get('#account-menu').find(LINK).exists()).toBe(true)
    })

    it('en anglais : « My MCP connections », vers /en/mcp-connections', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader('/en', undefined, undefined, undefined, 'en')

      await openDesktopAccountMenu(wrapper)

      expect(wrapper.get('#account-menu-desktop a[href="/en/mcp-connections"]').text()).toBe(MENU_EN.mcpConnections)
      expect(wrapper.get(DESKTOP_TOGGLE).text()).toBe(MENU_EN.myAccount)
    })

    it('« Déconnexion » du menu déconnecte et mène à l\'accueil', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const authRepository = createStubAuthRepository({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper, router } = await mountHeader('/fr/about', authRepository)

      await openDesktopAccountMenu(wrapper)
      await wrapper.get('#account-menu-desktop').findAll('button').find((button) => MENU.logout === button.text())?.trigger('click')
      await flushPromises()

      expect(authRepository.logout).toHaveBeenCalledOnce()
      expect(router.currentRoute.value.path).toBe('/fr')
    })

    it('menu du compte mobile : l\'entrée de la page courante est distinguée visuellement (#748)', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader('/fr/mcp-connections')

      await openAccountMenu(wrapper)

      const current = wrapper.get(`#account-menu ${LINK}`)
      expect(current.classes()).toContain('active')
      expect(current.attributes('aria-current')).toBe('page')
      const other = wrapper.get('#account-menu a[href="/fr/assistant"]')
      expect(other.classes()).not.toContain('active')
      expect(other.attributes('aria-current')).toBeUndefined()
    })

    it('menu ouvert : aucune violation d\'accessibilité détectable', async () => {
      await primeAuthState({ username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      await openDesktopAccountMenu(wrapper)

      await expectNoAccessibilityViolation(wrapper)
    })

    it('menu du compte mobile ouvert, avec le menu de l\'écran large dans le DOM : aucune violation', async () => {
      await primeAuthState({ username: 'super', roles: ['ROLE_SUPER', 'ROLE_USER'] })
      const { wrapper } = await mountHeader()

      await openAccountMenu(wrapper)

      await expectNoAccessibilityViolation(wrapper)
    })
  })
})
