# frozen_string_literal: true

require "rails_helper"

describe "member form tag picker", :js, type: :feature do
  before do
    @admin = FactoryBot.create(:unit_membership, :admin)
    @unit = @admin.unit
    @member = FactoryBot.create(:unit_membership, unit: @unit)
    login_as(@admin.user, scope: :user)
  end

  it "focuses the search field when the picker opens" do
    visit edit_unit_unit_membership_path(@unit, @member)
    # the members list loads lazily behind the modal and autofocuses its own search box
    expect(page).to have_css("turbo-frame#main[complete]", visible: :all)

    find("details#tags summary").click

    expect(page).to have_field("tag_search_", placeholder: "Type to create or find a tag")
    expect(page.evaluate_script("document.activeElement.id")).to eq("tag_search_")
  end
end
