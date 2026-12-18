# OpenSearch Endpoints Structure

This document explains which requests Quepid sends to OpenSearch, what each part of the request
does, and what your cluster needs to support. Use it to configure OpenSearch for Quepid, set up
access rules or a gateway in front of the cluster, or work out why a feature isn't returning what
you expect.

All the examples use the TMDB demo index at `https://quepid-opensearch.dev.o19s.com:9000/tmdb`.
Substitute your own cluster URL and index.

## Connecting Quepid to OpenSearch

Quepid connects to OpenSearch in one of two ways:

1. **Direct browser requests** (default). Your browser sends each search straight to the cluster,
   so OpenSearch must allow CORS from Quepid's domain. Many teams prefer this in production because
   search traffic doesn't pass through Quepid.
2. **Proxy Requests**. The Quepid server sends the request on your browser's behalf, so CORS
   doesn't apply and the cluster only needs to be reachable from the Quepid server. This is often
   the fastest way to get unblocked during Case Setup, but it routes search traffic through Quepid,
   so check with your operations team first.

If OpenSearch runs on HTTPS, Quepid must also run on HTTPS, so you may be asked to reload Quepid
using the matching protocol.

## Ping OpenSearch During Case Setup

The Case Setup Wizard checks that OpenSearch is available and responding. If it isn't, Quepid opens
the **Advanced** section and suggests workarounds. The quickest fix is usually **Proxy Requests**,
which needs no changes to OpenSearch. If your team prefers direct browser access, configure CORS on
OpenSearch instead. You can also skip the check and fix your connection later in the Case Settings
window.

Request

```
POST https://quepid-opensearch.dev.o19s.com:9000/tmdb/_search

{
  "explain": true,
  "profile": true,
  "_source": "*",
  "highlight": {
    "fields": {
      "*": {}
    }
  },
  "from": 0,
  "size": 10
}
```

1. `_source: "*"` returns every field, so the wizard can list your fields for you to choose from.
1. `explain`, `profile` and `highlight` are added to every search Quepid sends (see [Queries](#queries)). The check only needs documents back.

Response

```
{
  "took": 1,
  "timed_out": false,
  "_shards": { "total": 1, "successful": 1, "skipped": 0, "failed": 0 },
  "hits": {
    "total": { "value": 8516, "relation": "eq" },
    "max_score": 1,
    "hits": [
      {
        "_index": "tmdb",
        "_id": "43004",
        "_score": 1,
        "_source": {
          "id": "43004",
          "title": "Long Day's Journey Into Night",
          "overview": "The film follows one day in the lives of the Tyrone family...",
          "cast": "Katharine Hepburn Ralph Richardson Jason Robards Dean Stockwell Jeanne Barr",
          "genres": ["Drama", "History"],
          "release_date": "1962-10-09T00:00:00Z",
          "poster_path": "https://image.tmdb.org/t/p/w185/v0LN26HmrCEgZiDGpO3xJGkb9OK.jpg"
        },
        "_explanation": { "value": 1, "description": "*:*", "details": [] }
      }
    ]
  }
}
```

## Queries

Each query in your case is sent to the index's `_search` API as a POST with a JSON body.

Request

```
POST https://quepid-opensearch.dev.o19s.com:9000/tmdb/_search

{
  "query": {
    "multi_match": {
      "query": "star wars",
      "type": "best_fields",
      "fields": [
        "title^10",
        "overview",
        "cast"
      ]
    }
  },
  "explain": true,
  "profile": true,
  "_source": [
    "_id",
    "title",
    "poster_path",
    "overview",
    "cast"
  ],
  "highlight": {
    "fields": {
      "title": {},
      "poster_path": {},
      "overview": {},
      "cast": {}
    }
  },
  "from": 0,
  "size": 10
}
```

Quepid combines your try's query with these:

1. `query` comes from your try's query in the Query Sandbox, with the query text from your case filled in wherever the try uses `#$query##`.
1. `_source` lists the fields from the **Displayed Fields** setting.
1. `explain: true` returns the explain information that shows how each document matched and was scored. If your cluster doesn't return it, results still appear, but without the explain details.
1. `profile: true` asks OpenSearch for query timing information. Quepid doesn't display it today.
1. `highlight` asks OpenSearch to highlight the matching terms in your displayed fields.
1. `size: 10` is the number of results to show, set by **Number of Results to Show**.
1. `from: 0` is the offset into the results. It increases when you page through more results, for example `from: 10` for the second page.

Response

The response is a standard OpenSearch search response. Quepid reads `hits.total` for the result
count, `_id` and `_source` for each document, `highlight` for highlighted snippets, and
`_explanation` for the explain view. The explanation is shortened here:

```
{
  "took": 12,
  "timed_out": false,
  "_shards": { "total": 1, "successful": 1, "skipped": 0, "failed": 0 },
  "hits": {
    "total": { "value": 781, "relation": "eq" },
    "max_score": 107.58037,
    "hits": [
      {
        "_index": "tmdb",
        "_id": "11",
        "_score": 107.58037,
        "_source": {
          "title": "Star Wars",
          "overview": "Princess Leia is captured and held hostage by the evil Imperial forces...",
          "cast": "Mark Hamill Harrison Ford Carrie Fisher Peter Cushing Alec Guinness ...",
          "poster_path": "https://image.tmdb.org/t/p/w185/6FfCtAuVAW8XJjZ7eWeLibRLWTw.jpg"
        },
        "highlight": {
          "title": ["<em>Star</em> <em>Wars</em>"]
        },
        "_explanation": {
          "value": 107.58037,
          "description": "max of:",
          "details": [
            {
              "value": 107.58037,
              "description": "sum of:",
              "details": [
                { "value": 54.016174, "description": "weight(title:star in 1153) [PerFieldSimilarity], result of:", "details": ["..."] },
                { "value": 53.56419, "description": "weight(title:war in 1153) [PerFieldSimilarity], result of:", "details": ["..."] }
              ]
            }
          ]
        }
      }
    ]
  },
  "profile": { "shards": ["..."] }
}
```

### Using Search Templates

To run a stored search template, point the endpoint at the index's template API,
`/tmdb/_search/template`, and put the template's `id` and its `params` in your try's query. Quepid
sends `from` and `size` inside `params`, so your template must use them to page through results.
Quepid doesn't add `_source` or `highlight` to a template request; set the returned fields in the
template itself.

## Find and Rate Missing Documents

The Find and Rate Missing Documents modal sends two kinds of request to OpenSearch. The first runs
a query you write, to find documents your try didn't return so you can rate them. The second looks
up every document already rated for the query by its id.

### Find Documents

This uses the same `POST /_search` request as a regular query. The query body is editable in the modal, so you can use any OpenSearch query supported by your endpoint.

### List All Documents That Have Been Rated

The **Already Rated Documents** list replaces your query with a `terms` query on your id field,
listing the documents rated for this query:

```
POST https://quepid-opensearch.dev.o19s.com:9000/tmdb/_search

{
  "query": {
    "terms": {
      "_id": ["11", "12180", "26748", "29963", "370071"]
    }
  },
  "from": 0,
  "size": 10
}
```

`_id` is the id field from your case settings.

## Show Only Rated Documents

**Show only rated** lists the rated documents that your try's query matches, in the order your
query ranks them. Quepid wraps your query in a `bool` query that filters on the rated documents'
ids:

```
POST https://quepid-opensearch.dev.o19s.com:9000/tmdb/_search

{
  "query": {
    "bool": {
      "should": {
        "multi_match": {
          "query": "star wars",
          "type": "best_fields",
          "fields": [
            "title^10",
            "overview",
            "cast"
          ]
        }
      },
      "filter": {
        "terms": {
          "_id": [
            "11",
            "12180",
            "26748",
            "29963",
            "370071"
          ]
        }
      }
    }
  },
  "explain": true,
  "profile": true,
  "_source": [
    "_id",
    "title",
    "poster_path",
    "overview",
    "cast"
  ],
  "highlight": {
    "fields": {
      "title": {},
      "poster_path": {},
      "overview": {},
      "cast": {}
    }
  },
  "from": 0,
  "size": 10
}
```

The `filter` lists the documents rated for this query. Because it filters your query, a rated
document your query doesn't match at all isn't listed.

## Snapshot Comparison

When you compare the current try with a snapshot, Quepid looks up the snapshot's documents by id to
show their current fields, using a `terms` query on your id field:

```
POST https://quepid-opensearch.dev.o19s.com:9000/tmdb/_search

{
  "query": {
    "terms": {
      "_id": ["11", "12180", "26748"]
    }
  },
  "size": 3
}
```

Quepid looks up a snapshot's documents 15 at a time, so a larger snapshot sends several of these
requests.

## View Document

From the document details modal, you can open the document's raw OpenSearch record in a new browser
window. This is an ordinary link your browser opens, so it doesn't use Proxy Requests: your browser
must be able to reach the cluster directly.

```
https://quepid-opensearch.dev.o19s.com:9000/tmdb/_doc/11?pretty=true
```
