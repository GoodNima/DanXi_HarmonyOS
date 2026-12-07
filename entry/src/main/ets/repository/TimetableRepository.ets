import { AppState } from '../common/AppState'
import { AcademicAccount } from '../common/AcademicAccount'
import { AcademicCalendar } from '../common/AcademicCalendar'
import { AppLanguage } from '../common/AppLanguage'
import { PreferencesUtil } from '../util/PreferencesUtil'
import { Course, SemesterInfo } from '../model/Academic'
import { ScheduleEdits, TimetableSchedule } from '../model/TimetableSchedule'
import { TeachingCalendar } from '../model/TeachingCalendar'
import { FduRepository } from './FduRepository'

export interface ScheduleSnapshot {
  semester: SemesterInfo
  courses: Course[]
  updatedAt: number
  semesterCheckedAt?: number
  historicalDiary?: boolean
}

interface DefaultTermSelection { semester: SemesterInfo; checkedAt: number }

class ScheduleRequest {
  order: number = 0
  networkStarted: boolean = false
  task: Promise<ScheduleSnapshot> | null = null
}

/** Cached whole-semester activities, isolated by account AND academic role. */
export class TimetableRepository {
  private static pending: Map<string, ScheduleRequest> = new Map<string, ScheduleRequest>()
  private static nextOrder: number = 0
  private static savedOrder: Map<string, number> = new Map<string, number>()
  private static writes: Promise<void> = Promise.resolve()
  private static readonly CACHE_AGE_MS: number = 30 * 60 * 1000

  static owner(): string { return encodeURIComponent(AppState.getPerson().getStudentId() || 'guest') + '_' + AcademicAccount.group() }
  static termKey(semester: SemesterInfo): string { return encodeURIComponent(semester.id || semester.startDate || 'undated') }

  static graduateTermId(now: Date = new Date()): string {
    // A manual Monday adjusts week labels, not the identity of the server's
    // current term. Preserve local edits when that Monday is corrected.
    const candidate = TeachingCalendar.termAtDate(AcademicCalendar.cachedTerms(), now)
    // A calendar from a previous academic year cannot identify today's term.
    const official = candidate && now.getTime() - Date.parse(candidate.startDate + 'T00:00:00') <= 210 * 86400000 ? candidate : undefined
    const date = official ? new Date(official.startDate + 'T00:00:00') : now
    const month = date.getMonth()
    const fall = month >= 7 || (!official && month === 0)
    const year = date.getFullYear() - (!official && month === 0 ? 1 : 0)
    return 'graduate-' + String(year) + (fall ? '-fall' : '-spring')
  }

  static async semesters(force: boolean = false): Promise<SemesterInfo[]> {
    if (!AppState.isLoggedIn() || AcademicAccount.isGraduate()) return []
    return FduRepository.getInstance().getSemesters(force)
  }

  static async cached(selected?: SemesterInfo, monday: string = AcademicCalendar.start()): Promise<ScheduleSnapshot | undefined> {
    const owner: string = TimetableRepository.owner()
    const choice = TimetableRepository.usesServerDefault(selected, monday) || (selected !== undefined && !AcademicAccount.isGraduate()) ?
      await TimetableRepository.defaultTerm(owner) : undefined
    const snapshot = await TimetableRepository.readCached(owner, selected, monday, choice)
    return owner === TimetableRepository.owner() ? snapshot : undefined
  }

  private static async readCached(owner: string, selected: SemesterInfo | undefined, monday: string,
    choice?: DefaultTermSelection): Promise<ScheduleSnapshot | undefined> {
    try {
      const undergraduate: boolean = AcademicAccount.group() === 'undergraduate'
      const prefs = PreferencesUtil.getInstance()
      const defaultId = choice?.semester.id ?? ''
      const base = 'timetable_cache_' + owner
      const term = selected ? TimetableRepository.termKey(selected) : encodeURIComponent(defaultId)
      let raw = await prefs.getString(term ? base + '_' + term : base, '')
      if (!raw && term) {
        raw = await prefs.getString(base, '')
      }
      if (!raw) return undefined
      const snapshot = JSON.parse(raw) as ScheduleSnapshot
      if (!Array.isArray(snapshot.courses) || !snapshot.semester || !snapshot.semester.id) return undefined
      const expectedId = selected?.id || defaultId
      if (expectedId && snapshot.semester.id !== expectedId) return undefined
      if (!selected && monday && !TimetableRepository.matchesDate(snapshot.semester, monday)) return undefined
      // Historical diary rows already contain weeks relative to the requested Monday.
      if (snapshot.historicalDiary && monday && snapshot.semester.startDate !== monday) return undefined
      TimetableRepository.applyDefaultTerm(snapshot, choice)
      // Older undergraduate snapshots stored the original JWGL week masks.
      if (undergraduate && !snapshot.historicalDiary) {
        snapshot.courses.forEach((course: Course) => TimetableSchedule.alignJwglSunday(course))
      }
      snapshot.courses = TimetableSchedule.merge(snapshot.courses)
      return snapshot
    } catch (e) { return undefined }
  }

  static async load(semester?: SemesterInfo, force: boolean = false): Promise<ScheduleSnapshot> {
    const owner = TimetableRepository.owner()
    const monday: string = AcademicCalendar.start()
    const key = owner + ':' + (semester?.id ?? '') + ':' + monday
    const pending = TimetableRepository.pending.get(key)
    if (pending && pending.task !== null) {
      const snapshot = await pending.task
      if (force && !pending.networkStarted) return TimetableRepository.load(semester, true)
      return snapshot
    }
    const request: ScheduleRequest = new ScheduleRequest()
    request.order = ++TimetableRepository.nextOrder
    const task = TimetableRepository.read(semester, owner, monday, force, request)
    request.task = task
    TimetableRepository.pending.set(key, request)
    try { return await task }
    finally {
      if (TimetableRepository.pending.get(key) === request) TimetableRepository.pending.delete(key)
      if (TimetableRepository.pending.size === 0) TimetableRepository.savedOrder.clear()
    }
  }

  private static matchesDate(semester: SemesterInfo, monday: string): boolean {
    if (AcademicAccount.isGraduate()) return semester.id === TimetableRepository.graduateTermId(new Date(monday + 'T00:00:00'))
    return TeachingCalendar.forMonday([semester], monday) !== undefined
  }

  private static usesServerDefault(selected: SemesterInfo | undefined, monday: string): boolean {
    return selected === undefined && !monday && !AcademicAccount.isGraduate()
  }

  private static defaultTermKey(owner: string): string {
    return 'timetable_default_term_' + owner
  }

  private static async defaultTerm(owner: string): Promise<DefaultTermSelection | undefined> {
    try {
      const raw = await PreferencesUtil.getInstance().getString(TimetableRepository.defaultTermKey(owner), '')
      if (!raw) return undefined
      // Previous versions stored a bare ID. It still identifies a preview while offline.
      if (!raw.startsWith('{')) return { semester: { id: raw, name: '', startDate: '' }, checkedAt: 0 }
      const choice = JSON.parse(raw) as DefaultTermSelection
      return choice.semester?.id && Number.isFinite(choice.checkedAt) ? choice : undefined
    } catch (e) { return undefined }
  }

  private static fresh(updatedAt: number): boolean {
    const now = Date.now()
    return updatedAt > 0 && now >= updatedAt && now - updatedAt < TimetableRepository.CACHE_AGE_MS
  }

  private static applyDefaultTerm(snapshot: ScheduleSnapshot, choice?: DefaultTermSelection): void {
    if (choice && choice.semester.id === snapshot.semester.id && choice.checkedAt > 0 &&
      choice.checkedAt >= (snapshot.semesterCheckedAt ?? 0)) {
      snapshot.semester = choice.semester
      snapshot.semesterCheckedAt = choice.checkedAt
    }
  }

  private static async read(selected: SemesterInfo | undefined, owner: string, monday: string, force: boolean, request: ScheduleRequest): Promise<ScheduleSnapshot> {
    const serverDefault = TimetableRepository.usesServerDefault(selected, monday)
    const useCachedTerm = !force && (serverDefault || (selected !== undefined && !AcademicAccount.isGraduate()))
    let choice = useCachedTerm ? await TimetableRepository.defaultTerm(owner) : undefined
    const verifiedDefault = serverDefault && choice !== undefined && TimetableRepository.fresh(choice.checkedAt)
    if (owner !== TimetableRepository.owner()) throw new Error('Account changed')
    if (!force && (!serverDefault || verifiedDefault)) {
      const snapshot = await TimetableRepository.readCached(owner, selected, monday, choice)
      if (owner !== TimetableRepository.owner()) throw new Error('Account changed')
      if (snapshot && TimetableRepository.fresh(snapshot.updatedAt)) return snapshot
    }
    let chosen: SemesterInfo | undefined = selected
    let semesterCheckedAt: number = 0
    if (!AcademicAccount.isGraduate()) {
      if (serverDefault) {
        // The JWGL client retains the catalogue for its whole session. Request
        // a new catalogue when the persisted default needs revalidation.
        chosen = verifiedDefault ? choice?.semester :
          (AppState.isLoggedIn() ? await FduRepository.getInstance().getCurrentSemester(true) : undefined)
        if (chosen !== undefined && !verifiedDefault) choice = { semester: chosen, checkedAt: Date.now() }
        semesterCheckedAt = choice?.checkedAt ?? 0
      } else {
        const semesters: SemesterInfo[] = await TimetableRepository.semesters(force)
        chosen = selected ? semesters.find((row: SemesterInfo) => row.id === selected.id) :
          TeachingCalendar.forMonday(semesters, monday)
        if (force) semesterCheckedAt = Date.now()
      }
      if (owner !== TimetableRepository.owner()) throw new Error('Account changed')
      if (chosen === undefined) throw new Error(AppLanguage.text($r('app.string.timetable_semester_not_found'), 0, monday))
    } else {
      chosen = { id: TimetableRepository.graduateTermId(monday ? new Date(monday + 'T00:00:00') : new Date()),
        name: '', startDate: monday }
    }
    if (!force) {
      const snapshot = await TimetableRepository.readCached(owner, chosen, monday, choice)
      if (owner !== TimetableRepository.owner()) throw new Error('Account changed')
      if (snapshot && TimetableRepository.fresh(snapshot.updatedAt)) {
        if (serverDefault && choice && !verifiedDefault) await TimetableRepository.saveDefaultTerm(owner, monday, choice)
        return snapshot
      }
    }
    if (AcademicAccount.isGraduate() && chosen.id !== TimetableRepository.graduateTermId()) {
      const snapshot: ScheduleSnapshot | undefined = await TimetableRepository.cached(chosen, monday)
      if (!force && snapshot !== undefined) return snapshot
      request.networkStarted = true
      const courses: Course[] = await FduRepository.getInstance().getGraduateHistory(monday)
      if (owner !== TimetableRepository.owner()) throw new Error('Account changed')
      const history: ScheduleSnapshot = { semester: chosen, courses: courses, updatedAt: Date.now(), historicalDiary: true }
      return TimetableRepository.saveSnapshot(history, owner, monday, request.order)
    }
    request.networkStarted = true
    const courses = TimetableSchedule.merge(await FduRepository.getInstance().getCourses(chosen.id))
    const fetched: ScheduleSnapshot = { semester: chosen, courses: courses, updatedAt: Date.now() }
    if (semesterCheckedAt > 0) fetched.semesterCheckedAt = semesterCheckedAt
    const snapshot = await TimetableRepository.saveSnapshot(fetched, owner, monday, request.order)
    if (serverDefault && choice && !verifiedDefault) await TimetableRepository.saveDefaultTerm(owner, monday, choice)
    TimetableRepository.applyDefaultTerm(snapshot, choice)
    return snapshot
  }

  private static async saveDefaultTerm(owner: string, monday: string, choice: DefaultTermSelection): Promise<void> {
    if (owner !== TimetableRepository.owner()) throw new Error('Account changed')
    if (monday !== AcademicCalendar.start()) return
    // Persist the verified default without rewriting the independent course cache.
    await PreferencesUtil.getInstance().putString(TimetableRepository.defaultTermKey(owner), JSON.stringify(choice))
  }

  private static async saveSnapshot(snapshot: ScheduleSnapshot, owner: string, monday: string, order: number): Promise<ScheduleSnapshot> {
    const save = TimetableRepository.writes.then(async (): Promise<ScheduleSnapshot> => {
      // Evaluate ordering and ownership when the preference writes actually run.
      if (owner !== TimetableRepository.owner()) throw new Error('Account changed')
      const base = 'timetable_cache_' + owner
      const term = base + '_' + TimetableRepository.termKey(snapshot.semester)
      if ((TimetableRepository.savedOrder.get(term) ?? 0) > order) {
        const newer = await TimetableRepository.readCached(owner, snapshot.semester, monday)
        if (owner !== TimetableRepository.owner()) throw new Error('Account changed')
        return newer ?? snapshot
      }
      const prefs = PreferencesUtil.getInstance()
      const encoded = JSON.stringify(snapshot)
      await prefs.putString(term, encoded)
      TimetableRepository.savedOrder.set(term, order)
      if (owner !== TimetableRepository.owner()) throw new Error('Account changed')
      if (monday === AcademicCalendar.start() && (TimetableRepository.savedOrder.get(base) ?? 0) < order) {
        await prefs.putString(base, encoded)
        TimetableRepository.savedOrder.set(base, order)
      }
      return snapshot
    })
    // A failed preference write must not prevent later requests from saving.
    TimetableRepository.writes = save.then((): void => {}, (): void => {})
    return save
  }

  static async edits(semester: SemesterInfo): Promise<ScheduleEdits> {
    try {
      const raw = await PreferencesUtil.getInstance().getString('timetable_edits_' + TimetableRepository.owner() + '_' + TimetableRepository.termKey(semester), '')
      const edits = raw ? JSON.parse(raw) as ScheduleEdits : { added: [], hidden: [] } as ScheduleEdits
      return { added: Array.isArray(edits.added) ? edits.added.filter((course: Course) => TimetableSchedule.valid(course)) : [],
        hidden: Array.isArray(edits.hidden) ? edits.hidden.filter((key: string) => typeof key === 'string') : [] }
    } catch (e) { return { added: [], hidden: [] } }
  }

  static async saveEdits(semester: SemesterInfo, edits: ScheduleEdits): Promise<void> {
    await PreferencesUtil.getInstance().putString('timetable_edits_' + TimetableRepository.owner() + '_' + TimetableRepository.termKey(semester), JSON.stringify(edits))
  }
}
