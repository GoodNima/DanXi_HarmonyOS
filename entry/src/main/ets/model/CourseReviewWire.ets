/** Field rules shared by the DanKe detail parser and the compact TaskPool parser. */
export class CourseReviewWire {
  static record(value: Object): Record<string, Object> | null {
    if (value === null || typeof value !== 'object' || Array.isArray(value)) return null
    return value as Record<string, Object>
  }

  static integer(value: Object | undefined): number {
    return typeof value === 'number' && Number.isSafeInteger(value) ? value : 0
  }

  static count(value: Object | undefined): number | undefined {
    return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : undefined
  }

  static text(value: Object | undefined): string {
    return typeof value === 'string' ? value : ''
  }

  static courses(group: Record<string, Object>): Object[] | undefined {
    const rows = group['course_list'] ?? group['courseList']
    return Array.isArray(rows) ? rows as Object[] : undefined
  }

  static reviews(course: Record<string, Object>): Object[] | undefined {
    const rows = course['review_list'] ?? course['reviewList']
    return Array.isArray(rows) ? rows as Object[] : undefined
  }
}
