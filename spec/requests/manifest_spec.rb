# frozen_string_literal: true

require "rails_helper"

describe "web app manifest", type: :request do
  it "points only at icons that exist" do
    get "/manifest.json"

    expect(response).to have_http_status(:ok)
    icons = JSON.parse(response.body)["icons"]
    expect(icons.map { |icon| icon["sizes"] }).to include("192x192", "512x512")
    icons.each do |icon|
      expect(Rails.public_path.join(icon["src"].delete_prefix("/"))).to exist
    end
  end
end
