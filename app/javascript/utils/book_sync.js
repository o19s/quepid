import { putJson } from "api/json"
import { isSameId } from "utils/record_identity"

// Takes the live queries' rateable docs. A pair stores the title and the try's displayed fields
// (`subsList`), as Legacy did, not every field the engine returned.
export function buildQueryDocPairsPayload(queries) {
  return queries.flatMap((query) =>
    (query.docs || []).map((doc, index) => {
      const fields = Object.values(doc.subsList || {}).reduce(
        (result, field) => {
          result[field.field] = field.value
          return result
        },
        { title: doc.title }
      )

      fields.title = doc.title

      const rawTitle = doc.doc?.title ?? doc.doc?.origin?.()?.title
      if (rawTitle !== undefined && rawTitle !== doc.title) {
        fields.title_field = rawTitle
      }

      const hasThumb = typeof doc.hasThumb === "function" ? doc.hasThumb() : doc.hasThumb
      const hasImage = typeof doc.hasImage === "function" ? doc.hasImage() : doc.hasImage

      if (hasThumb) {
        fields.thumb = doc.thumb_options?.prefix
          ? `${doc.thumb_options.prefix}${doc.thumb}`
          : doc.thumb
      }

      if (hasImage) {
        fields.image = doc.image_options?.prefix
          ? `${doc.image_options.prefix}${doc.image}`
          : doc.image
      }

      return {
        query_text: query.queryText,
        doc_id: doc.id,
        position: query.docPositions?.[index] ?? index + 1,
        document_fields: fields
      }
    })
  )
}

export async function populateBook({ bookId, caseId, queries }) {
  return putJson(`api/books/${bookId}/populate`, {
    case_id: caseId,
    query_doc_pairs: buildQueryDocPairsPayload(queries)
  })
}

export function createBookSyncRuntime({ logger = console } = {}) {
  let caseId = null
  let bookId = null
  let autoPopulate = false
  let syncedPairs = {}

  const configure = ({
    caseId: nextCaseId,
    bookId: nextBookId,
    autoPopulate: nextAutoPopulate
  }) => {
    if (!isSameId(caseId, nextCaseId) || !isSameId(bookId, nextBookId)) syncedPairs = {}
    caseId = nextCaseId
    bookId = nextBookId
    autoPopulate = nextAutoPopulate === true
  }

  const reset = () => {
    syncedPairs = {}
  }

  const getSyncCacheStats = (targetBookId = bookId) => ({
    bookId: targetBookId,
    syncedPairsCount: Object.keys(syncedPairs[targetBookId] || {}).length
  })

  const sync = async (queries) => {
    if (caseId == null || bookId == null || !autoPopulate) return

    const cache = (syncedPairs[bookId] ||= {})
    const queriesToSync = queries.flatMap((query) => {
      const docPositions = []
      const docs = (query.docs || []).filter((doc, index) => {
        const key = `${query.queryText}:${doc.id}`
        if (cache[key]) return false
        cache[key] = true
        docPositions.push(index + 1)
        return true
      })
      return docs.length > 0 ? [{ ...query, docs, docPositions }] : []
    })
    if (queriesToSync.length === 0) return

    // A 204 acknowledges one queued job, not its completion. Submit all new
    // pairs together so the book's busy guard cannot reject later batches.
    try {
      await populateBook({ bookId, caseId, queries: queriesToSync })
    } catch (error) {
      queriesToSync.forEach((query) =>
        query.docs.forEach((doc) => {
          delete cache[`${query.queryText}:${doc.id}`]
        })
      )
      // 409 means an earlier sync for this book is still queued or running: expected, not a failure.
      if (error?.status === 409) {
        logger.info("Book is busy with an earlier sync; these results will be retried:", error)
      } else {
        logger.error("Failed to sync book query_doc_pairs:", error)
      }
      throw new Error(
        "Book auto-sync could not accept new case results. Retry the search after the book's current case book sync finishes.",
        { cause: error }
      )
    }
  }

  return { configure, getSyncCacheStats, reset, sync }
}
