# frozen_string_literal: true

require 'test_helper'

class HomeDepotDataTest < ActiveSupport::TestCase
  let(:user) { users(:random) }
  let(:files) { HomeDepotData.for(user) }

  setup do
    @directory = Pathname.new(Dir.mktmpdir('home_depot'))
    HomeDepotData.directory = @directory
    @uploads = Dir.mktmpdir('uploads')
  end

  teardown do
    HomeDepotData.directory = nil
    FileUtils.rm_rf(@directory)
    FileUtils.rm_rf(@uploads)
  end

  def zip_of entries
    path = File.join(@uploads, 'upload.zip')
    Zip::OutputStream.open(path) do |zip|
      entries.each do |file, content|
        zip.put_next_entry(file)
        zip.write(content)
      end
    end
    path
  end

  test 'keeps the three files from the zip Kaggle gives, each zipped once more inside it' do
    assert_not files.uploaded?

    files.store!(home_depot_zip)

    assert_predicate files, :uploaded?
    HOME_DEPOT_FILES.each { |file, content| assert_equal content, File.binread(files.folder.join(file)) }
    assert_empty Dir.glob(@directory.join('**/*.part'))
  end

  test 'takes a zip of the plain files too, in a folder' do
    files.store!(zip_of(HOME_DEPOT_FILES.transform_keys { |file| "home-depot/#{file}" }.merge('__MACOSX/home-depot/._train.csv' => 'x')))

    assert_predicate files, :uploaded?
  end

  test 'refuses a zip without one of the files, and keeps nothing of it' do
    error = assert_raises(HomeDepotData::Error) { files.store!(home_depot_zip(HOME_DEPOT_FILES.except('attributes.csv'))) }

    assert_match(/The zip has no attributes\.csv/, error.message)
    assert_not files.uploaded?
    assert_empty Dir.glob(@directory.join('**/*.{csv,part}'))
  end

  test 'refuses a file without the columns the competition has, and keeps what was uploaded before' do
    files.store!(home_depot_zip)

    error = assert_raises(HomeDepotData::Error) { files.store!(home_depot_zip(HOME_DEPOT_FILES.merge('train.csv' => "a,b\n1,2\n"))) }

    assert_match(/train\.csv does not start with the columns/, error.message)
    assert_equal HOME_DEPOT_FILES['train.csv'], File.binread(files.folder.join('train.csv'))
  end

  test 'reads the rows as UTF-8, from the ISO-8859-1 the competition wrote' do
    files.store!(home_depot_zip)
    titles = []
    files.each_row(:train) { |row| titles << row['product_title'] }

    assert_includes titles, 'Delta 90° Shower Faucet'
    assert(titles.all? { |title| Encoding::UTF_8 == title.encoding && title.valid_encoding? })
  end

  test 'reads the columns by name when the header line has a byte order mark or spaces' do
    train = HOME_DEPOT_FILES['train.csv'].sub('"search_term"'.b, 'search_term '.b)
    descriptions = "\xEF\xBB\xBF".b + HOME_DEPOT_FILES['product_descriptions.csv']
    files.store!(home_depot_zip(HOME_DEPOT_FILES.merge('train.csv' => train, 'product_descriptions.csv' => descriptions)))
    products = []
    files.each_row(:descriptions) { |row| products << row['product_uid'] }

    assert_equal 4, files.query_total
    assert_equal %w[100001 100002 100003 100099], products
  end

  test 'counts the distinct search terms uploaded, and none before an upload' do
    assert_nil files.query_total

    files.store!(home_depot_zip)

    assert_equal 4, files.query_total, 'angle bracket, l bracket, shower faucet, deck over; the blank one is not a term'
  end

  test 'deletes the files once they have been imported, and then says to upload them again' do
    files.store!(home_depot_zip)

    files.discard!

    assert_not files.uploaded?
    assert_empty Dir.glob(@directory.join('**/*.csv'))
    error = assert_raises(HomeDepotData::Error) { files.each_row(:train) { |_| nil } }
    assert_match(/upload them again/, error.message)
  end

  test 'refuses a file that is not a zip' do
    path = File.join(@uploads, 'train.csv')
    File.binwrite(path, HOME_DEPOT_FILES['train.csv'])

    error = assert_raises(HomeDepotData::Error) { files.store!(path) }

    assert_match(/could not read that file as a zip/, error.message)
  end

  test 'keeps the uploads of two users apart' do
    theirs = HomeDepotData.for(users(:doug))
    files.store!(home_depot_zip)

    assert_not theirs.uploaded?

    theirs.store!(home_depot_zip(HOME_DEPOT_FILES.merge('train.csv' => HOME_DEPOT_FILES['train.csv'].lines.first(2).join)))

    assert_equal [ 4, 1 ], [ files.query_total, theirs.query_total ]

    theirs.discard!

    assert_predicate files, :uploaded?
  end

  test 'hands an upload to one case, and takes it back unless there is a newer one' do
    first = Case.create!(case_name: 'First', owner: user)
    second = Case.create!(case_name: 'Second', owner: user)
    files.store!(home_depot_zip)
    files.hand_to(first)

    assert_not files.uploaded?
    assert_equal 4, HomeDepotData.for(first).query_total
    assert_raises(HomeDepotData::Error) { files.hand_to(second) }

    files.take_back(first)

    assert_predicate files, :uploaded?
    assert_not HomeDepotData.for(first).uploaded?

    files.hand_to(first)
    files.store!(home_depot_zip(HOME_DEPOT_FILES.merge('train.csv' => HOME_DEPOT_FILES['train.csv'].lines.first(2).join)))
    files.take_back(first)

    assert_equal 1, files.query_total, 'the newer upload is kept'
    assert_not HomeDepotData.for(first).uploaded?
    assert_nothing_raised { files.take_back(second) }
  end
end
