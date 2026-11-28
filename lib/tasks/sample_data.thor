# frozen_string_literal: true

require 'colorize'
require 'zip'

# rubocop:disable-next Style/StringConcatenation
class SampleData < Thor
  # The Playwright specs key off this case id as RICH_CASE_FIXTURE_ID (test/playwright/case_helpers.ts) -
  # rename one and rename the other to match.
  RICH_CASE_FIXTURE_ID = 219

  # Typeahead cases against TMDB: each completes what someone has typed so far into one kind of
  # field, so every query is a partial name.
  TYPEAHEAD_CASES = [
    { case_name: 'Typeahead: Title',    field: 'title',     queries: [ 'star wa', 'harry pot', 'the godf' ] },
    { case_name: 'Typeahead: Actor',    field: 'cast',      queries: [ 'tom han', 'meryl str', 'denzel wash' ] },
    # Director alone sends Solr's JSON Query DSL (a JSON POST body) where the others send
    # classic URL params, so the sample data exercises both request shapes. A cross-origin JSON
    # POST needs a CORS preflight, which quepid-solr.dev.o19s.com doesn't answer, so this case
    # goes through Quepid's proxy (tmdb_solr_proxied_endpoint) instead of the JSONP endpoint.
    { case_name: 'Typeahead: Director', field: 'directors', queries: [ 'steven spiel', 'stanley kub', 'martin scor' ],
      json_query_dsl: true }
  ].freeze

  # The tuning story each typeahead case's tries tell, oldest first: match the phrase typed so far
  # (the last word as a prefix, so "tom han" finds Tom Hanks but not Tom Berenger beside a Han),
  # then rank those matches by how many people voted for the movie, then by votes and rating.
  TYPEAHEAD_BOOSTS = [
    nil,
    'log(sum(vote_count,1))',
    'product(vote_average,log(sum(vote_count,1)))'
  ].freeze

  # rubocop:disable Metrics/AbcSize
  # rubocop:disable Metrics/MethodLength
  # rubocop:disable Metrics/BlockLength
  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity

  desc 'sample_data', 'load the sample data'
  long_desc <<-LONGDESC
  `sample_data`

  EXAMPLES:

  $ thor sample_data
  LONGDESC
  def sample_data
    load_environment

    # Search Endpoints
    print_step 'Seeding search endpoints................'

    statedecoded_solr_endpoint = ::SearchEndpoint.find_or_create_by search_engine: :solr,
                                                                    endpoint_url: 'http://quepid-solr.dev.o19s.com:8985/solr/statedecoded/select', api_method: 'JSONP'
    tmdb_solr_endpoint = ::SearchEndpoint.find_or_create_by name: 'TMDB Solr', search_engine: :solr,
                                                            endpoint_url: 'http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select', api_method: 'JSONP'
    tmdb_solr_proxied_endpoint = ::SearchEndpoint.find_or_create_by name: 'TMDB Solr (proxied, JSON Query DSL)', search_engine: :solr,
                                                                    endpoint_url: 'http://quepid-solr.dev.o19s.com:8985/solr/tmdb/select', api_method: 'POST',
                                                                    proxy_requests: true

    tmdb_es_endpoint = ::SearchEndpoint.find_or_create_by   search_engine: :es,
                                                            endpoint_url: 'http://quepid-elasticsearch.dev.o19s.com:9206/tmdb/_search', api_method: 'POST',
                                                            proxy_requests: true

    ::SearchEndpoint.find_or_create_by search_engine:  :search_api,
                                       endpoint_url:   'https://opensourceconnections.com/?s=eric',
                                       api_method:     'GET',
                                       proxy_requests: true

    search_api_endpoint = ::SearchEndpoint.find_or_create_by search_engine: :searchapi,
                                                             name: 'Edinburgh University Website',
                                                             endpoint_url: 'https://search.ed.ac.uk', api_method: 'GET',
                                                             proxy_requests: true,
                                                             test_query: 'q=mental',
                                                             mapper_code: File.read(Rails.root.join('test/fixtures/files/edinburgh_uni_searchapi_mapper_code.js'))

    static_endpoint = ::SearchEndpoint.find_or_create_by search_engine: :static,
                                                         name: 'Static Endpoint',
                                                         endpoint_url: 'TO_BE_UPDATED', api_method: 'GET'

    # Mirrors the wizard's Vespa tile (MapperBasedSearchEngine) instead of hardcoding its
    # config here, so the demo endpoint always matches whatever the wizard currently offers.
    vespa_engine = ::MapperBasedSearchEngine.find('vespa')

    vespa_endpoint = ::SearchEndpoint.find_or_create_by search_engine:                 :searchapi,
                                                        mapper_based_search_engine_id: vespa_engine.id,
                                                        endpoint_url:                  vespa_engine.search_url,
                                                        api_method:                    vespa_engine.api_method,
                                                        proxy_requests:                vespa_engine.proxy_requests,
                                                        custom_headers:                vespa_engine.custom_headers,
                                                        mapper_code:                   vespa_engine.mapper_code

    # Same idea for Qdrant: its demo "tmdb" collection carries a 'dense' named vector
    # (sentence-transformers/all-minilm-l6-v2, 384 dims -- see docs/endpoints_qdrant.md), so
    # unlike Vespa's demo query_params (plain BM25) this is a real vector-search round-trip.
    qdrant_engine = ::MapperBasedSearchEngine.find('qdrant')

    qdrant_endpoint = ::SearchEndpoint.find_or_create_by search_engine:                 :searchapi,
                                                         mapper_based_search_engine_id: qdrant_engine.id,
                                                         endpoint_url:                  qdrant_engine.search_url,
                                                         api_method:                    qdrant_engine.api_method,
                                                         proxy_requests:                qdrant_engine.proxy_requests,
                                                         custom_headers:                qdrant_engine.custom_headers,
                                                         mapper_code:                   qdrant_engine.mapper_code

    print_step 'End of seeding search endpoints................'

    # Users
    print_step 'Seeding users................'

    ######################################
    # Defaults
    ######################################

    search_url = 'http://quepid-solr.dev.o19s.com:8985/solr/statedecoded/select'

    user_defaults = user_default_params

    try_defaults = try_default_params

    ######################################
    # Admin User
    ######################################

    user_specifics = {
      administrator: true,
      name:          'Admin User',
      email:         'quepid+admin@o19s.com',
    }
    user_params = user_defaults.merge(user_specifics)
    seed_user user_params
    print_user_info user_params

    ######################################
    # User with ES Case
    ######################################

    user_specifics = {
      name:  'User with ES Case',
      email: 'quepid+es@o19s.com',
    }
    user_params = user_defaults.merge(user_specifics)
    seed_user user_params
    print_user_info user_params

    ######################################
    # User with Realistic Activity
    ######################################

    user_specifics = {
      name:          'User with Realistic Activity',
      email:         'quepid+realisticActivity@o19s.com',
      administrator: true,
    }
    user_params = user_defaults.merge(user_specifics)
    realistic_activity_user = seed_user user_params
    print_user_info user_params

    # go ahead and assign the end point to this person.
    tmdb_solr_endpoint.owner = realistic_activity_user
    tmdb_solr_proxied_endpoint.owner = realistic_activity_user
    tmdb_es_endpoint.owner = realistic_activity_user
    search_api_endpoint.owner = realistic_activity_user
    static_endpoint.owner = realistic_activity_user
    vespa_endpoint.owner = realistic_activity_user
    qdrant_endpoint.owner = realistic_activity_user

    statedecoded_solr_endpoint.save
    tmdb_solr_endpoint.save
    tmdb_solr_proxied_endpoint.save
    tmdb_es_endpoint.save
    search_api_endpoint.save
    static_endpoint.save
    vespa_endpoint.save
    qdrant_endpoint.save

    # Embedders
    print_step 'Seeding embedders................'

    # Local Ollama, same host the AI judges use -- no API key needed. all-minilm is the same
    # model (sentence-transformers/all-minilm-l6-v2, 384 dims) the Qdrant demo collection's
    # 'dense' vector was built with, so the QDRANT CASE below gets real nearest-neighbour
    # results instead of a vector no document was indexed against.
    ollama_connection = ::Connection.find_or_create_by provider: 'ollama', base_url: 'http://ollama:31434' do |connection|
      connection.name        = 'Ollama'
      connection.auth_scheme = 'none'
      connection.owner       = realistic_activity_user
    end
    minilm_embedder = ::Embedder.find_or_create_by name: 'MiniLM Embedder (Ollama)' do |embedder|
      embedder.provider   = 'ollama'
      embedder.connection = ollama_connection
      embedder.model      = 'all-minilm'
      embedder.owner      = realistic_activity_user
    end
    print_step "Seeded embedder: name: #{minilm_embedder.name}, provider: #{minilm_embedder.provider}"

    print_step 'End of seeding embedders................'

    ######################################
    # OSC Team Owner
    ######################################

    user_specifics = {
      name:  'OSC Team Owner',
      email: 'quepid+oscOwner@o19s.com',
    }
    user_params    = user_defaults.merge(user_specifics)
    osc_owner_user = seed_user user_params
    print_user_info user_params

    ######################################
    # OSC Team Member
    ######################################

    user_specifics = {
      name:  'OSC Team Member',
      email: 'quepid+oscMember@o19s.com',
    }
    user_params     = user_defaults.merge(user_specifics)
    osc_member_user = seed_user user_params
    print_user_info user_params

    ######################################
    # Qwen on Ollama Judge
    ######################################

    user_specifics = {
      name:          'Qwen on Ollama Judge',
      system_prompt: LlmProvider::CHAT_SYSTEM_PROMPT,
    }
    user_params = user_specifics # user_defaults.merge(user_specifics)
    osc_ai_judge = seed_judge user_params
    # The judges run on connections of the user who owns them; the OSC team shares the judges.
    osc_ai_judge.owner ||= realistic_activity_user
    osc_ai_judge.connection = ollama_connection
    osc_ai_judge.judge_options = {
      llm_provider:    'ollama',
      llm_model:       'qwen3:0.6b',
      llm_api_version: '',
    }
    osc_ai_judge.save!
    print_user_info user_params

    print_step 'End of seeding users................'

    # Cases
    print_step 'Seeding cases................'

    ######################################
    # Solr Case
    ######################################

    # Graded 0-3 relevance, scored with the communal 4-point nDCG@10 (its book shares the scale).
    ndcg_scorer = ::Scorer.communal.find_by!(name: 'nDCG@10')
    solr_case = realistic_activity_user.cases.find_or_create_by case_name: 'SOLR CASE'
    solr_case.update scorer: ndcg_scorer
    solr_try = solr_case.tries.latest
    solr_params = {
      field_spec:   'id:id, title:title, overview, cast, thumb:poster_path',
      query_params: 'q=#$query##&defType=edismax&qf=text_all&pf=title&tie=1.0&bf=vote_average',
    }
    solr_try.search_endpoint = tmdb_solr_endpoint
    solr_try.update solr_params
    [ 'star wars', 'Star Trek', 'starman' ].each do |query_text|
      solr_case.queries.find_or_create_by(query_text: query_text)
    end
    print_case_info solr_case

    ######################################
    # ES Case
    ######################################

    es_case = realistic_activity_user.cases.find_or_create_by case_name: 'ES CASE'
    es_try = es_case.tries.latest
    es_params = {
      field_spec:   'id:_id, title:title',
      query_params: '{"query": {"match_all": {}}}',
    }
    es_try.search_endpoint = tmdb_es_endpoint
    es_try.update es_params
    es_case.queries.find_or_create_by(query_text: 'love')
    print_case_info es_case

    ######################################
    # Search API Case
    ######################################

    searchapi_case = realistic_activity_user.cases.find_or_create_by case_name: 'SEARCHAPI CASE'
    searchapi_try = searchapi_case.tries.latest
    searchapi_params = {
      field_spec:   'id:id, title:title, url',
      query_params: 'q=#$query##',
    }
    searchapi_try.search_endpoint = search_api_endpoint
    searchapi_try.update searchapi_params

    searchapi_case.queries.find_or_create_by(query_text: 'student accomodation')
    print_case_info searchapi_case

    ######################################
    # Static Case
    ######################################

    static_case = realistic_activity_user.cases.find_or_create_by case_name: 'STATIC CASE'
    static_try = static_case.tries.latest
    static_try.search_endpoint = static_endpoint
    static_try.update field_spec: 'id:id, title:title, thumb:image_url', query_params: 'q=#$query##'

    duck_query_text = 'https://upload.wikimedia.org/wikipedia/commons/thumb/b/bf/Bucephala-albeola-010.jpg/250px-Bucephala-albeola-010.jpg'
    static_case.queries.find_or_create_by(query_text: duck_query_text)

    if static_case.snapshots.none?
      snapshot = static_case.snapshots.create(name: 'Duck and Swan Results')
      duck_docs = {
        duck_query_text => {
          docs: [
            { id: 'bufflehead-001',     position: 1,  fields: { title: 'Bufflehead Duck', image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/1/11/Drake_Bufflehead_LBI_%28cropped%29.png/330px-Drake_Bufflehead_LBI_%28cropped%29.png' } },
            { id: 'mallard-001',        position: 2,  fields: { title: 'Mallard Duck',         image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/b/bf/Anas_platyrhynchos_male_female_quadrat.jpg/330px-Anas_platyrhynchos_male_female_quadrat.jpg' } },
            { id: 'mandarin-001',       position: 3,  fields: { title: 'Mandarin Duck',        image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/7/75/Mandarin_duck_%28Aix_galericulata%29.jpg/330px-Mandarin_duck_%28Aix_galericulata%29.jpg' } },
            { id: 'wood-duck-001',      position: 4,  fields: { title: 'Wood Duck',            image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/e/e7/Wood_Duck_Wissahickon_Creek.png/330px-Wood_Duck_Wissahickon_Creek.png' } },
            { id: 'teal-001',           position: 5,  fields: { title: 'Green-winged Teal',    image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/0/07/Green-winged_Teal%2C_Port_Aransas%2C_Texas.jpg/330px-Green-winged_Teal%2C_Port_Aransas%2C_Texas.jpg' } },
            { id: 'mute-swan-001',      position: 6,  fields: { title: 'Mute Swan',            image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/a/a2/CygneVaires.jpg/330px-CygneVaires.jpg' } },
            { id: 'whooper-swan-001',   position: 7,  fields: { title: 'Whooper Swan',         image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/1/1c/Cygnus_cygnus_Singschwan.jpg/330px-Cygnus_cygnus_Singschwan.jpg' } },
            { id: 'trumpeter-swan-001', position: 8,  fields: { title: 'Trumpeter Swan',       image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/d/d8/Trumpeter_swans_in_winter.jpg/330px-Trumpeter_swans_in_winter.jpg' } },
            { id: 'eider-001',          position: 9,  fields: { title: 'Common Eider Duck',    image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/1/15/%D0%9F%D1%83%D1%85%D1%96%D0%B2%D0%BA%D0%B0_%D0%BD%D0%B0_%D0%9A%D1%96%D0%BD%D0%B1%D1%83%D1%80%D0%BD%D1%81%D1%8C%D0%BA%D0%B8%D0%B9_%D0%BA%D0%BE%D1%81%D1%96.jpg/330px-%D0%9F%D1%83%D1%85%D1%96%D0%B2%D0%BA%D0%B0_%D0%BD%D0%B0_%D0%9A%D1%96%D0%BD%D0%B1%D1%83%D1%80%D0%BD%D1%81%D1%8C%D0%BA%D0%B8%D0%B9_%D0%BA%D0%BE%D1%81%D1%96.jpg' } },
            { id: 'canvasback-001',     position: 10, fields: { title: 'Canvasback Duck',      image_url: 'https://upload.wikimedia.org/wikipedia/commons/thumb/e/e1/Aythya_valisineria_at_Las_Gallinas_Wildlife_Ponds.jpg/330px-Aythya_valisineria_at_Las_Gallinas_Wildlife_Ponds.jpg' } }
          ],
        },
      }
      SnapshotManager.new(snapshot).import_queries(duck_docs)
    end

    static_endpoint.endpoint_url = "http://localhost:3000/api/cases/#{static_case.id}/snapshots/#{static_case.snapshots.first.id}/search"
    static_endpoint.save

    print_case_info static_case

    ######################################
    # Vespa Case
    ######################################

    vespa_case = realistic_activity_user.cases.find_or_create_by case_name: 'VESPA CASE'
    vespa_try = vespa_case.tries.latest
    vespa_params = {
      field_spec:   "id:#{vespa_engine.id_field}, title:#{vespa_engine.title_field}, #{vespa_engine.additional_fields.join(', ')}",
      query_params: vespa_engine.query_params,
    }
    vespa_try.search_endpoint = vespa_endpoint
    vespa_try.update vespa_params

    %w[star matrix love].each do |query_text|
      vespa_case.queries.find_or_create_by(query_text: query_text)
    end

    print_case_info vespa_case

    ######################################
    # Qdrant Case (dense vector search)
    ######################################

    qdrant_case = realistic_activity_user.cases.find_or_create_by case_name: 'QDRANT CASE'
    qdrant_try = qdrant_case.tries.latest
    qdrant_params = {
      field_spec:   "id:#{qdrant_engine.id_field}, title:#{qdrant_engine.title_field}, #{qdrant_engine.additional_fields.join(', ')}",
      # The 'dense' named vector in the demo collection, not qdrant_engine.query_params'
      # BM25 default -- this is what actually exercises the embedder's vector end to end.
      query_params: '{"query": {"nearest": "#$qOption.query_vec##"}, "using": "dense", "with_payload": true, "limit": 10}',
    }
    qdrant_try.search_endpoint = qdrant_endpoint
    qdrant_try.update qdrant_params

    # Queries chosen per docs/endpoints_qdrant.md's own comparison: both share little or no
    # vocabulary with their best dense matches, so the contrast with BM25 is visible.
    [ 'space rebels fight the empire', 'killer robot from the future' ].each do |query_text|
      qdrant_case.queries.find_or_create_by(query_text: query_text)
    end

    # Setting embedder directly (unlike picking one in the UI) doesn't itself enqueue a
    # vectorisation run -- Api::V1::CaseEmbeddersController#update does that explicitly, so
    # we do too, or the queries would sit at "pending" forever with nothing to unstick them.
    qdrant_case.embedder = minilm_embedder
    qdrant_case.save
    ::VectorizeCaseQueriesJob.enqueue_for(qdrant_case)

    print_case_info qdrant_case

    print_step 'End of seeding cases................'

    # Ratings
    print_step 'Seeding ratings................'

    tens_of_queries_case = realistic_activity_user.cases.find_or_create_by case_name: '10s of Queries', nightly: true

    docs_lookup = {}
    generator = ::RatingsGenerator.new search_url, { number: 20 }

    if tens_of_queries_case.queries.count >= 20
      # Ratings already exist from a prior run of this task - re-fetch each
      # existing query's own results directly instead of generating a fresh
      # random set (which wouldn't line up with the already-persisted
      # queries), so document_fields still get populated on every
      # idempotent re-run, not just the first.
      tens_of_queries_case.queries.find_each do |query|
        generator.fetch_docs_for_query(query.query_text).each do |item|
          docs_lookup["#{item[:query_text]}|#{item[:doc_id]}"] = item[:doc]
        end
      end
    else
      ratings = generator.generate_ratings

      # Create lookup hash for document fields by query_text and doc_id
      generator.docs.each do |item|
        key = "#{item[:query_text]}|#{item[:doc_id]}"
        docs_lookup[key] = item[:doc]
      end

      options = { format: :hash }
      service = ::RatingsImporter.new tens_of_queries_case, ratings, options

      service.import

      print_step 'Seeded 10s of queries'
    end

    print_step 'End of seeding ratings................'

    # Tries
    print_step 'Seeding tries................'

    30.times do |counter|
      try_specifics = {
        try_number:   counter,
        query_params: 'q=#$query##' + "&magicBoost=#{counter + 2}",
      }

      try_params = try_defaults.merge(try_specifics)

      new_try = tens_of_queries_case.tries.build try_params

      try_number = tens_of_queries_case.last_try_number + 1

      new_try.try_number = try_number
      tens_of_queries_case.last_try_number = try_number

      new_try.save

      score_specifics = {
        user:       realistic_activity_user,
        try:        new_try,
        score:      (0.01 * counter),
        scorer:     tens_of_queries_case.scorer,
        created_at: DateTime.now - (30 - counter).days,
        updated_at: DateTime.now - (30 - counter).days,
      }
      new_case_score = tens_of_queries_case.scores.build(score_specifics)
      new_case_score.save

      tens_of_queries_case.save

      # seventy percent of the time lets grab a new origin for the try in the tree
      # 30 percent of the time we just add a new one
      parent_try = tens_of_queries_case.tries.sample if rand(0..100) <= 70
      new_try.parent = parent_try

      new_try.save
    end

    print_step 'End of seeding tries................'

    seed_e2e_fixture tens_of_queries_case, realistic_activity_user

    # Teams
    print_step 'Seeding teams................'

    ######################################
    # OSC Team
    ######################################

    osc = ::Team.where(name: 'OSC').first_or_create
    osc.members << osc_owner_user unless osc.members.include?(osc_owner_user)
    osc.members << osc_member_user unless osc.members.include?(osc_member_user)
    osc.members << realistic_activity_user unless osc.members.include?(realistic_activity_user)
    osc.members << osc_ai_judge unless osc.members.include?(osc_ai_judge)
    osc.cases << tens_of_queries_case unless osc.cases.include?(tens_of_queries_case)
    osc.search_endpoints << statedecoded_solr_endpoint unless osc.search_endpoints.include?(statedecoded_solr_endpoint)
    print_step 'End of seeding teams................'

    # Books
    print_step 'Seeding books................'

    book = ::Book.where(name: 'Book of Ratings').first_or_create

    book.owner = realistic_activity_user
    book.scale = Scorer.system_default_scorer.scale
    book.scale_with_labels = Scorer.system_default_scorer.scale_with_labels

    book.teams << osc unless book.teams.include?(osc)
    book.ai_judges << osc_ai_judge unless book.ai_judges.include?(osc_ai_judge)
    book.save

    # A book for SOLR CASE, on nDCG@10's 0-3 scale so its judgements and the case's ratings line up.
    star_movies_book = ::Book.where(name: 'Book of Star Movies').first_or_create
    star_movies_book.owner = realistic_activity_user
    star_movies_book.scale = ndcg_scorer.scale
    star_movies_book.scale_with_labels = ndcg_scorer.scale_with_labels
    star_movies_book.teams << osc unless star_movies_book.teams.include?(osc)
    # Attached, not auto-run: it judges when someone starts it from the book.
    star_movies_book.ai_judges << osc_ai_judge unless star_movies_book.ai_judges.include?(osc_ai_judge)
    star_movies_book.save
    solr_case.update book: star_movies_book
    populate_book_from_case_run star_movies_book, solr_case, realistic_activity_user if star_movies_book.query_doc_pairs.none?

    # this code copied from populate_controller.rb and should be in a service...
    # has a hacked in judgement creator...
    tens_of_queries_case.queries.each do |query|
      query.ratings.each_with_index do |rating, index|
        query_doc_pair = book.query_doc_pairs.find_or_create_by query_text: query.query_text,
                                                                doc_id:     rating.doc_id,
                                                                position:   index

        # Populate document_fields from the docs lookup
        lookup_key = "#{query.query_text}|#{rating.doc_id}"
        query_doc_pair.document_fields = docs_lookup[lookup_key].except('id') if docs_lookup[lookup_key]

        # A re-run would otherwise re-append a judgement for a user who
        # already has one on this pair, failing its uniqueness validation
        # and - since it's the same unsaved record - losing the
        # document_fields assignment above along with it.
        query_doc_pair.judgements << Judgement.new(rating: rating.rating, user: osc_member_user) unless query_doc_pair.judgements.exists?(user: osc_member_user)
        query_doc_pair.save
      end

      book.reload
      book.query_doc_pairs.sample(3).each do |query_doc_pair|
        unless query_doc_pair.judgements.exists?(user: realistic_activity_user)
          query_doc_pair.judgements << Judgement.new(rating: query_doc_pair.judgements.first.rating,
                                                     user:   realistic_activity_user)
        end
        query_doc_pair.save
      end
    end

    # Multiple Cases
    print_step 'Seeding typeahead cases................'

    TYPEAHEAD_CASES.each do |typeahead|
      endpoint = typeahead[:json_query_dsl] ? tmdb_solr_proxied_endpoint : tmdb_solr_endpoint
      seed_typeahead_case typeahead, realistic_activity_user, endpoint
    end

    print_step 'End of typeahead cases................'
    print_step ''
    print_step 'Run `bin/docker s` and browse to http://localhost:3000. Log in with quepid+realisticactivity@o19s.com / password.'
  end

  desc 'large_data', 'load the very large sample data'
  long_desc <<-LONGDESC
  `large_data`

  EXAMPLES:

  $ thor sample_data:large_data
  LONGDESC

  def large_data
    load_environment

    print_step 'Seeding large cases...............'

    ######################################
    # Defaults
    ######################################

    search_url = 'http://quepid-solr.dev.o19s.com:8985/solr/statedecoded/select'

    user_defaults = user_default_params

    try_defaults = try_default_params

    statedecoded_solr_endpoint = ::SearchEndpoint.find_or_create_by search_engine: :solr,
                                                                    endpoint_url: 'http://quepid-solr.dev.o19s.com:8985/solr/statedecoded/select', api_method: 'JSONP'

    ######################################
    # User with 100s of Queries
    ######################################

    user_specifics = {
      name:          'User with 100s of Queries',
      email:         'quepid+100sOfQueries@o19s.com',
      administrator: true,
    }
    user_params = user_defaults.merge(user_specifics)
    hundreds_of_queries_user = seed_user user_params
    print_user_info user_params

    ######################################
    # User with 1000s of Queries
    ######################################

    user_specifics = {
      name:          'User with 1000s of Queries',
      email:         'quepid+1000sOfQueries@o19s.com',
      administrator: true,
    }
    user_params = user_defaults.merge(user_specifics)
    thousands_of_queries_user = seed_user user_params
    print_user_info user_params

    osc = ::Team.where(name: 'OSC').first_or_create
    osc.members << hundreds_of_queries_user unless osc.members.include?(hundreds_of_queries_user)
    osc.members << thousands_of_queries_user unless osc.members.include?(thousands_of_queries_user)

    osc.search_endpoints << statedecoded_solr_endpoint unless osc.search_endpoints.include?(statedecoded_solr_endpoint)
    osc.save!

    hundreds_of_queries_case = hundreds_of_queries_user.cases.create case_name: '100s of Queries'
    solr_try = hundreds_of_queries_case.tries.latest
    solr_try.update try_defaults
    solr_try.search_endpoint = statedecoded_solr_endpoint
    solr_try.save

    # was 200
    unless hundreds_of_queries_case.queries.count > 400
      generator = ::RatingsGenerator.new search_url, { number: 400, show_progress: true }
      ratings   = generator.generate_ratings

      options = { format: :hash, show_progress: true }
      service = ::RatingsImporter.new hundreds_of_queries_case, ratings, options

      service.import

      print_step 'Seeded 100s of queries'
    end

    thousands_of_queries_case = thousands_of_queries_user.cases.create case_name: '1000s of Queries'
    solr_try = thousands_of_queries_case.tries.latest
    solr_try.update try_defaults
    solr_try.search_endpoint = statedecoded_solr_endpoint
    solr_try.save

    unless thousands_of_queries_case.queries.count > 5000
      generator = ::RatingsGenerator.new search_url, { number: 5000, show_progress: true }
      ratings   = generator.generate_ratings

      options = { format: :hash, show_progress: true }
      service = ::RatingsImporter.new thousands_of_queries_case, ratings, options

      service.import

      print_step 'Seeded 1000s of queries'
    end
  end

  desc 'haystack_party', 'load the haystack rating party data'
  long_desc <<-LONGDESC
  `haystack_party`

  EXAMPLES:

  $ thor haystack_party
  LONGDESC
  def haystack_party
    load_environment

    contents = unzip_file_in_memory(Rails.root.join('db/sample_data/haystack_rating_party_case.json.zip'))
    data = JSON.parse(contents)
    case_params = data.to_h.deep_symbolize_keys

    realistic_activity_user = ::User.by_email('quepid+realisticActivity@o19s.com').first

    @case = ::Case.find_by(id: 6789)
    @case&.destroy

    @case = ::Case.new(id: 6789)
    options = { force_create_users: true }
    case_importer = ::CaseImporter.new @case, realistic_activity_user, case_params, options

    case_importer.validate
    case_importer.import

    print_step 'About to import book........'
    contents = unzip_file_in_memory(Rails.root.join('db/sample_data/haystack_rating_party_book.json.zip'))
    data = JSON.parse(contents)
    book_params = data.to_h.deep_symbolize_keys

    @book = ::Book.find_by(id: 25)
    @book&.really_destroy
    @book = ::Book.new(id: 25)
    options = { force_create_users: true }
    book_importer = ::BookImporter.new @book, realistic_activity_user, book_params, options

    book_importer.validate
    book_importer.import

    osc = ::Team.find_by(name: 'OSC')

    @case.book = @book
    @case.teams << osc
    @book.teams << osc
    @case.save
    @book.save

    @case.snapshots.each do |snapshot|
      print_step "Delete #{snapshot.id}"
      snapshot.destroy!
    end

    snapshot_files = [ 'haystack_rating_party_snapshot_no-vector.json.zip',
                       'haystack_rating_party_snapshot_vector-2.json.zip',
                       'haystack_rating_party_snapshot_with-vector.json.zip' ]

    snapshot_files.each do |snapshot_file|
      print_step "Processing #{snapshot_file}"
      contents = unzip_file_in_memory(Rails.root.join('db', 'sample_data/', snapshot_file))
      data = JSON.parse(contents)
      snapshot_params = data.to_h.deep_symbolize_keys
      # map the sample data's query.id to the now created local query.id's
      sample_data_query_id_mapping = {}

      params = {
        id:         snapshot_params[:id],
        name:       snapshot_params[:name],
        created_at: snapshot_params[:created_at],
      }

      snapshot = @case.snapshots.create params

      snapshot_params[:queries].each do |q|
        query = @case.queries.find_by(query_text: q[:query_text] )
        sample_data_query_id_mapping[q[:query_id].to_s.to_sym] = query.id

        snapshot_query = snapshot.snapshot_queries.create({
          all_rated:         true,
          number_of_results: 1,
          score:             1,
          query:             query,
        })

        q[:ratings].each_with_index do |(key, value), index|
          query.ratings.create({
            doc_id: key,
            rating: value,
          })

          snapshot_query.snapshot_docs.create({
            explain:    nil,
            fields:     nil,
            position:   index + 1,
            doc_id:     key,
            rated_only: false,
          })
        end
      end
    end
  end
  # rubocop:enable Metrics/AbcSize
  # rubocop:enable Metrics/MethodLength
  # rubocop:enable Metrics/BlockLength
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  desc 'e2e_fixture', 'create the static case the Playwright e2e specs expect (case 219)'
  long_desc <<-LONGDESC
  `e2e_fixture`

  Clones the "10s of Queries" case (created by `sample_data`) into case #{RICH_CASE_FIXTURE_ID}, records a
  snapshot of its rated documents, and points the clone at a `static` search endpoint serving that
  snapshot, so test/playwright/case_helpers.ts works without a live search engine.

  EXAMPLES:

  $ thor sample_data:e2e_fixture
  LONGDESC
  def e2e_fixture
    load_environment

    source_case = ::Case.find_by case_name: '10s of Queries'
    if source_case.nil?
      print_step 'No "10s of Queries" case found; run `thor sample_data:sample_data` first.'
      return
    end

    seed_e2e_fixture source_case, source_case.owner
  end

  private

  # Hand-built fixture the Playwright specs assume exists: a clone of the "10s of Queries" case
  # (same queries and ratings) whose try searches a `static` endpoint backed by a snapshot, so no
  # external search engine is involved. The id is forced because case_helpers.ts hardcodes it
  # (override with QUEPID_E2E_CASE_ID).
  def seed_e2e_fixture source_case, user
    print_step 'Seeding e2e fixture case................'

    fixture_case = ::Case.find_by id: RICH_CASE_FIXTURE_ID
    if fixture_case.present?
      print_step "Case #{RICH_CASE_FIXTURE_ID} already exists (#{fixture_case.case_name}); leaving it alone."
      return
    end

    fixture_case = ::Case.new id: RICH_CASE_FIXTURE_ID, case_name: 'E2E Static Fixture (10s of Queries)'
    fixture_case.clone_case source_case, user, try: source_case.tries.latest, clone_queries: true, clone_ratings: true

    docs_by_query = {}
    fixture_case.queries.each do |query|
      docs = query.ratings.order(:id).each_with_index.map do |rating, index|
        { id: rating.doc_id, position: index + 1, fields: { title: rating.doc_id } }
      end
      docs_by_query[query.query_text] = { docs: docs }
    end

    snapshot = fixture_case.snapshots.create name: 'E2E Static Fixture Results'
    ::SnapshotManager.new(snapshot).import_queries(docs_by_query)

    static_endpoint = ::SearchEndpoint.create! search_engine: :static, name: 'E2E Static Fixture (10s of Queries) Endpoint', owner: user,
                                               endpoint_url: "http://localhost:3000/api/cases/#{fixture_case.id}/snapshots/#{snapshot.id}/search",
                                               api_method: 'GET'

    fixture_case.tries.latest.update! search_endpoint: static_endpoint, field_spec: 'id:id, title:title',
                                      query_params: 'q=#$query##'

    print_case_info fixture_case
  end

  def seed_typeahead_case typeahead, user, endpoint
    return if user.cases.exists?(case_name: typeahead[:case_name])

    kase = user.cases.create case_name: typeahead[:case_name]
    typeahead[:queries].each { |query_text| kase.queries.create query_text: query_text }

    field_spec = 'id:id, title:title, thumb:poster_path'
    field_spec += ", #{typeahead[:field]}" unless 'title' == typeahead[:field]

    # A new case starts with an empty try 1; the first boost fills it in and later ones branch from it.
    parent_try = nil
    TYPEAHEAD_BOOSTS.each_with_index do |boost, index|
      kase_try = parent_try ? kase.tries.build(try_number: kase.last_try_number + 1, parent: parent_try) : kase.tries.latest
      kase_try.update! search_endpoint: endpoint, field_spec: field_spec,
                       query_params: typeahead_query_params(typeahead, boost)
      kase.update! last_try_number: kase_try.try_number

      days_ago = TYPEAHEAD_BOOSTS.size - index
      kase.scores.create! user: user, try: kase_try, scorer: kase.scorer, score: (5 + index) / 10.0,
                          created_at: days_ago.days.ago, updated_at: days_ago.days.ago
      parent_try = kase_try
    end

    print_case_info kase
  end

  # The search for one typeahead try: a phrase prefix on the case's field, optionally
  # multiplied by a popularity function.
  def typeahead_query_params typeahead, boost
    prefix = format('{!complexphrase df=%<field>s}"#$query##*"', field: typeahead[:field])

    if typeahead[:json_query_dsl]
      query = boost ? { boost: { b: boost, query: prefix } } : prefix
      return { query: query, limit: 10 }.to_json
    end

    return format('defType=complexphrase&df=%<field>s&q="#$query##*"', field: typeahead[:field]) unless boost

    "q={!boost b=$popularity v=$typeahead}&typeahead=#{prefix}&popularity=#{boost}"
  end

  # Fills a book with a case's current results without a browser: runs the case's searches on the
  # server, as nightly evaluation does (RunCaseEvaluationJob records a snapshot and a score), then
  # adds each returned doc as a query/doc pair. Fields are stored under the try's field spec names
  # (title, thumb, ...), as the case page's book sync does, so the book shows titles and posters.
  def populate_book_from_case_run book, kase, user
    atry = kase.tries.latest
    ::RunCaseEvaluationJob.perform_now(kase, atry, user: user)
    snapshot = kase.snapshots.where(try: atry).order(:id).last
    field_spec = field_spec_sources(atry)

    snapshot.snapshot_queries.includes(:query, :snapshot_docs).find_each do |snapshot_query|
      snapshot_query.snapshot_docs.each do |snapshot_doc|
        raw = snapshot_doc.fields.present? ? JSON.parse(snapshot_doc.fields) : {}
        fields = field_spec.transform_values { |source| Array(raw[source]).join(', ').presence }.compact
        pair = book.query_doc_pairs.find_or_initialize_by(query_text: snapshot_query.query.query_text, doc_id: snapshot_doc.doc_id)
        pair.update!(position: snapshot_doc.position, document_fields: fields)
      end
    end
    print_step "Populated #{book.name} with #{book.query_doc_pairs.count} query/doc pairs from #{kase.case_name}"
  rescue StandardError => e
    print_step "Could not run #{kase.case_name} to populate #{book.name} (#{e.class}: #{e.message}); sync it from the case page instead."
  end

  # A try's field spec as { display name => Solr field }, e.g. 'thumb:poster_path' -> { 'thumb' => 'poster_path' }.
  def field_spec_sources atry
    atry.field_spec.split(/\s*,\s*/).to_h do |field|
      name, source = field.split(':', 2)
      [ name, source || name ]
    end.except('id')
  end

  def seed_judge hash
    ::AiJudge.find_by(name: hash[:name]) || ::AiJudge.create(hash)
  end

  def seed_user hash
    if hash[:email] && ::User.by_email(hash[:email]).exists?
      ::User.by_email(hash[:email]).first
    elsif hash[:name] && ::User.exists?(name: hash[:name])
      ::User.where(name: hash[:name]).first
    else
      ::User.create hash
    end
  end

  def unzip_file_in_memory zip_file
    Zip::File.open(zip_file) do |zip|
      entry = zip.first
      entry.get_input_stream.read
    end
  end

  def load_environment
    ENV['RAILS_ENV'] ||= 'development'
    require File.expand_path('config/environment.rb')
  end

  def print_step text
    puts text.blue
  end

  def print_user_info info
    print_step "Seeded user: email: #{info[:email]}, password: #{info[:password]}"
  end

  def print_case_info the_case
    print_step "Seeded case: name: #{the_case.case_name}, ID: #{the_case.id} for: #{the_case.owner.email}"
  end

  def user_default_params
    user_defaults = {
      administrator:         false,
      agreed:                true,
      agreed_time:           Time.zone.now,
      completed_case_wizard: true,
      name:                  'No Name',
      password:              'password',
      email:                 'foo@example.com',
    }
    user_defaults
  end

  def try_default_params
    statedecoded_solr_endpoint = ::SearchEndpoint.find_or_create_by search_engine: :solr,
                                                                    endpoint_url:  'http://quepid-solr.dev.o19s.com:8985/solr/statedecoded/select',
                                                                    api_method:    'JSONP'

    {
      try_number:         '1',
      query_params:       'q=#$query##',
      field_spec:         'id:id title:catch_line structure text',
      search_endpoint_id: statedecoded_solr_endpoint.id,

    }
  end
end
