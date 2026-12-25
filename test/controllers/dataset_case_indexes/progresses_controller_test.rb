# frozen_string_literal: true

require 'test_helper'

module DatasetCaseIndexes
  class ProgressesControllerTest < ActionDispatch::IntegrationTest
    let(:user) { users(:random) }

    # A book with documents, which is where Quepid has Haystack's.
    def give_documents
      @book = books(:book_of_star_wars_judgements)
      @case.update!(book: @book)
      @documents = DatasetDocuments.count(DatasetCatalog.find('haystack'), @case)
    end

    setup do
      login_user_for_integration_test user
      @case = Case.create!(case_name: 'Haystack case', owner: user)
      @link = CaseToDataset.create!(dataset: Dataset.for(user, 'haystack'), case: @case, status: 'done')
    end

    def make_endpoint engine, url, name: "My #{engine}", mapper: nil, owner: user
      SearchEndpoint.create!(owner: owner, name: name, search_engine: engine, mapper_based_search_engine_id: mapper, api_method: 'POST', endpoint_url: url)
    end

    test 'progress records how far the browser has got, and why it stopped' do
      es = make_endpoint(:es, 'http://localhost:9200/movies/_search')
      run = @link.start_indexing!('movies', in_browser: true)
      patch dataset_case_index_progress_url(@link), params: { search_endpoint_id: es.id, run: run, status: 'indexing', documents_indexed: 500 }

      assert_response :no_content
      @link.reload

      assert_equal [ 'indexing', 500, nil ], [ @link.indexing_status, @link.documents_indexed, @link.indexing_error ]

      patch dataset_case_index_progress_url(@link), params: { search_endpoint_id: es.id, run: run, status: 'failed', documents_indexed: 500, error: 'it broke' }

      assert_equal [ 'failed', 'it broke' ], [ @link.reload.indexing_status, @link.indexing_error ]
    end

    test 'progress of a run that another one has replaced, or of none, is refused and changes nothing' do
      es = make_endpoint(:es, 'http://localhost:9200/movies/_search')
      older = @link.start_indexing!('movies', in_browser: true)
      newer = @link.start_indexing!('films', in_browser: true)
      @link.record_progress!(run: newer, status: 'failed', documents_indexed: 7, error: 'it broke')

      [ { run: older }, { run: '' }, {} ].each do |run|
        patch dataset_case_index_progress_url(@link), params: { search_endpoint_id: es.id, status: 'done', documents_indexed: 500, **run }

        assert_response :conflict
        assert_equal [ 'films', 'failed', 7, 'it broke' ], [ @link.reload.index_name, @link.indexing_status, @link.documents_indexed, @link.indexing_error ]
      end
    end
  end
end
