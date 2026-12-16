# frozen_string_literal: true

require "rails_helper"

describe "packing lists breadcrumb", type: :request do
  let(:unit) { FactoryBot.create(:unit) }
  let(:admin) { FactoryBot.create(:member, :admin, unit: unit) }

  it "links the packing lists page back to Unit Setup, like its sibling pages" do
    login_as(admin.user, scope: :user)

    get "/u/#{unit.to_param}/packing_lists"

    back = Nokogiri::HTML(response.body).at_css("turbo-frame#main nav a[href='/u/#{unit.to_param}/settings']")
    expect(back).to be_present
  end
end
