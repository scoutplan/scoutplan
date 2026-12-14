# frozen_string_literal: true

require "rails_helper"

# The sidebar is fragment-cached. These run with caching on, as production does.
describe "sidebar caching", type: :request do
  let(:admin) { FactoryBot.create(:member, :admin) }
  let(:unit) { admin.unit }

  around do |example|
    store, caching = ActionController::Base.cache_store, ActionController::Base.perform_caching
    ActionController::Base.cache_store = ActiveSupport::Cache::MemoryStore.new
    ActionController::Base.perform_caching = true
    example.run
  ensure
    ActionController::Base.cache_store = store
    ActionController::Base.perform_caching = caching
    Flipper.disable(:messages)
  end

  def messages_link?
    get "/u/#{unit.to_param}/schedule/list"
    response.body.include?("href=\"/u/#{unit.to_param}/messages\"")
  end

  before { login_as(admin.user, scope: :user) }

  it "shows Messages as soon as the feature is switched on" do
    Flipper.disable(:messages)
    expect(messages_link?).to be(false)

    Flipper.enable(:messages)
    expect(messages_link?).to be(true)
  end

  it "hides Messages again when the feature is switched off" do
    Flipper.enable(:messages)
    expect(messages_link?).to be(true)

    Flipper.disable(:messages)
    expect(messages_link?).to be(false)
  end

  it "follows a change of the unit's name" do
    get "/u/#{unit.to_param}/schedule/list"
    unit.update!(name: "Troop 1234 Renamed")

    get "/u/#{unit.to_param}/schedule/list"

    sidebar = response.body[%r{<nav class="text-brand-700.*?</nav>}m]
    expect(sidebar).to include("Troop 1234 Renamed")
  end
end
