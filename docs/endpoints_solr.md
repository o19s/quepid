# Solr Endpoints Structure

This document explains which requests Quepid sends to Solr, what each parameter does, and what
your Solr needs to support. Use it to configure Solr for Quepid, set up access rules or a gateway
in front of Solr, or work out why a feature isn't returning what you expect.

All the examples use the TMDB demo collection at `http://quepid-solr.dev.o19s.com:8985/solr/tmdb`.
Substitute your own Solr URL and collection.

## Connecting Quepid to Solr

You choose how Quepid reaches Solr when you set up the search endpoint:

1. **JSONP** (the default for Solr). Your browser talks to Solr directly. JSONP avoids CORS, the
   browser rule that blocks a page on one domain from calling an API on another, so you don't need
   to change Solr's configuration. Your browser must be able to reach Solr, and Solr must allow the
   `json.wrf` parameter.
2. **GET**. Your browser talks to Solr directly with ordinary requests. Use this when Quepid and
   Solr are on the same domain and Quepid is Proxying requests, or when Solr (or a proxy in front of it) allows CORS from Quepid's
   domain.
3. **Proxy Requests**. The Quepid server sends the request to Solr on your browser's behalf, so
   CORS doesn't apply and Solr only needs to be reachable from the Quepid server. Proxying requires
   the GET API method, not JSONP.

If Solr runs on HTTPS, Quepid must also run on HTTPS, so you may be asked to reload Quepid using
the matching protocol.

With JSONP, Quepid adds a `json.wrf` parameter, and Solr wraps its JSON response in a function call
with that name:

```
http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select?q=yoursearchgoeshere&wt=json&json.wrf=quepidJsonpCallback._2
```

The function name, `quepidJsonpCallback._2` here, changes with every request. If you put something
in front of Solr, such as a gateway or a mock, that sees a `json.wrf` parameter, it must wrap the
JSON response in that function name:

```
quepidJsonpCallback._2({
  "responseHeader":{
    "zkConnected":true,
    "status":0,
    "QTime":0,
    "params":{
      "q":"*:*",
      "json.wrf":"quepidJsonpCallback._2",
      "debug":"true",
      "wt":"json"}},
  "response":{"numFound":100384,"start":0,"numFoundExact":true,"docs":[
      {
        "id":"43000",
        "title":["The Elusive Corporal"]},
      {
        "id":"43001",
        "title":["Sundays and Cybele"]}]
  }})
```

With GET or Proxy Requests, there is no `json.wrf` parameter, and Solr returns plain JSON:

```
{
  "responseHeader":{
    "zkConnected":true,
    "status":0,
    "QTime":0,
    "params":{
      "q":"*:*",
      "debug":"true",
      "wt":"json"}},
  "response":{"numFound":100384,"start":0,"numFoundExact":true,"docs":[
      {
        "id":"43000",
        "title":["The Elusive Corporal"]},
      {
        "id":"43001",
        "title":["Sundays and Cybele"]}]
  }
}
```

The rest of this document shows the JSONP form of each request. With GET or Proxy Requests, the
requests are the same without `json.wrf`.

## Ping Solr During Case Setup

The Case Setup Wizard checks that Solr is available and responding. If it isn't, Quepid suggests
workarounds. The quickest fix is usually **Proxy Requests**, which needs no changes to Solr. You
can also skip the check and fix your connection later in the Case Settings window.

```
http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select?q=*:*&fl=*&wt=json&debug=true&debug.explain.structured=true&hl=false&rows=10&json.wrf=quepidJsonpCallback._5
```

1. `q=*:*` matches all documents, to fetch a sample document. The check passes as long as at least one document comes back.
1. `fl=*` returns every field, so the wizard can list your fields for you to choose from.
1. `wt=json` asks for a JSON response, which Quepid requires.
1. `json.wrf=quepidJsonpCallback._5` is the JSONP callback name (JSONP only; see [Connecting Quepid to Solr](#connecting-quepid-to-solr)).

## Queries

Each query in your case is sent to Solr's `select` request handler.

```
http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select?q=star%20wars&fl=id title&wt=json&debug=true&debug.explain.structured=true&echoParams=all&hl=false&rows=10&start=0&json.wrf=quepidJsonpCallback._2
```

Quepid combines your try's query parameters with these:

1. `q=star%20wars` is the query text from your case, filled in wherever the try uses `#$query##`.
1. `fl=id title` comes from the **Displayed Fields** setting.
1. `wt=json` asks for a JSON response, which Quepid requires.
1. `debug=true&debug.explain.structured=true` returns the explain information that shows how each document matched and was scored. If your Solr doesn't allow debug output, results still appear, but without the explain details.
1. `echoParams=all` returns every parameter Solr used, including defaults from your request handler, so Quepid can show you the full query. Add `echoParams=none` to your try's parameters to turn this off.
1. `hl=false` turns off highlighting, which Quepid doesn't use.
1. `rows=10` is the number of results to show, set in the Settings Pane.
1. `start=0` is the offset into the results. It increases when you page through more results, for example `start=10` for the second page.
1. `json.wrf=quepidJsonpCallback._2` is the JSONP callback name (JSONP only).

## Find and Rate Missing Documents

The Find and Rate Missing Documents modal sends two kinds of request to Solr. The first runs a
query you write, to find documents your try didn't return so you can rate them. The second looks
up every document already rated for the query by its id.

### Find Documents

The modal opens with the try's query parameters, the query you clicked Missing Documents on filled in for `#$query##`. Edit them and click Search: Quepid sends exactly those parameters to Solr's `select` request handler and expects a JSON response.

```
http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select?q=title:war&fl=id title poster_path overview cast&wt=json&debug=true&debug.explain.structured=true&hl=false&rows=10&json.wrf=quepidJsonpCallback._8
```

1. `q=title:war` comes from the parameters you edited in the modal, for example a Lucene query on a field.
1. `fl=id title poster_path overview cast` comes from the **Displayed Fields** setting.
1. `wt=json` asks for a JSON response, which Quepid requires.
1. `debug=true&debug.explain.structured=true` returns the explain information. If your Solr doesn't allow debug output, results still appear, but without the explain details.
1. `hl=false` turns off highlighting, which Quepid doesn't use.
1. `rows=10` is the number of results to show, set in the Settings Pane.
1. `json.wrf=quepidJsonpCallback._8` is the JSONP callback name (JSONP only).

### List All Documents That Have Been Rated

This request uses Solr's `{!terms}` query parser to look up the rated documents by id.

```
http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select?qf=title%20id&rows=10&start=0&q={!terms%20f=id}193,13475&defType=lucene&fl=id title poster_path overview cast&wt=json&debug=true&debug.explain.structured=true&hl=false&json.wrf=quepidJsonpCallback._9
```

1. `q={!terms%20f=id}193,13475` looks up documents by id, in this case documents _193_ and _13475_. The list includes every rated document, so it grows as you rate more. `f=id` is the id field from your case settings.
1. `defType=lucene` selects the standard Lucene query parser, so the `{!terms}` lookup works even if your request handler defaults to another parser such as `edismax`.
1. `qf=title id` lists your title and id fields. The Lucene query parser ignores it.
1. `fl=id title poster_path overview cast` comes from the **Displayed Fields** setting.
1. `wt=json` asks for a JSON response, which Quepid requires.
1. `debug=true&debug.explain.structured=true` returns the explain information. If your Solr doesn't allow debug output, results still appear, but without the explain details.
1. `hl=false` turns off highlighting, which Quepid doesn't use.
1. `rows=10` is the number of results to show, set in the Settings Pane.
1. `json.wrf=quepidJsonpCallback._9` is the JSONP callback name (JSONP only).

## Show Only Rated Documents

**Show only rated** lists the rated documents that your try's query matches, in the order your
query ranks them. Quepid sends your normal query (see [Queries](#queries)) with one extra filter
on the rated documents' ids:

```
http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select?q=star%20wars&fq={!terms%20f=id}193,13475&fl=id title&wt=json&debug=true&debug.explain.structured=true&echoParams=all&hl=false&rows=10&start=0&json.wrf=quepidJsonpCallback._3
```

1. `fq={!terms%20f=id}193,13475` keeps only documents _193_ and _13475_, the documents rated for this query. `f=id` is the id field from your case settings.

Because this is a filter on your query, a rated document your query doesn't match at all isn't
listed.

## Snapshot Comparison

When you compare the current try with a snapshot, Quepid looks up the snapshot's documents by id to
show their fields.

```
http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select?defType=lucene&rows=15&q=id:(12697 OR 18645 OR 26965 OR 71714 OR 81899 OR 124136 OR 129848 OR 164258 OR 202337 OR 228649 OR 253150 OR 327390 OR 404021 OR 416182 OR 432613)&fl=id title poster_path overview cast&wt=json&hl=false&json.wrf=quepidJsonpCallback._2
```

1. `defType=lucene` selects the standard Lucene query parser, so the id lookup works whatever parser your request handler defaults to.
1. `rows=15` matches the number of ids in the request. Quepid looks up a snapshot's documents 15 at a time, so a larger snapshot sends several of these requests.
1. `q=id:(12697 OR 18645 ...)` looks up each document by your id field.
1. `fl=id title poster_path overview cast` comes from the **Displayed Fields** setting.
1. `wt=json` asks for a JSON response, which Quepid requires.
1. `hl=false` turns off highlighting, which Quepid doesn't use.
1. `json.wrf=quepidJsonpCallback._2` is the JSONP callback name (JSONP only).

## View Document

From the document details modal, you can open the document's raw Solr record in a new browser
window. This is an ordinary link your browser opens, so it doesn't use JSONP or Proxy Requests:
your browser must be able to reach Solr directly.

```
http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select?indent=true&wt=json&q=id:26965
```

1. `indent=true` pretty-prints the response.
1. `wt=json` returns the document as JSON.
1. `q=id:26965` looks up the document by your id field.
