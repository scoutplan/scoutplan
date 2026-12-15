# frozen_string_literal: true

require "rails_helper"

describe "filtering and grouping members by tag", type: :feature do
  let(:unit) { FactoryBot.create(:unit) }
  let(:admin) { FactoryBot.create(:member, :admin, unit: unit) }

  def member(first_name, last_name, tags: [])
    user = FactoryBot.create(:user, first_name: first_name, last_name: last_name, nickname: nil)
    FactoryBot.create(:member, unit: unit, user: user).tap do |m|
      m.tag_list = tags
      m.save!
    end
  end

  before do
    member("Ada", "Eagle", tags: ["Eagle Patrol"])
    member("Ben", "Eagleson", tags: ["Eagle Patrol", "NYLT"])
    member("Cal", "Hawk", tags: ["Hawk Patrol"])
    member("Dee", "Notag")
    login_as(admin.user, scope: :user)
  end

  it "shows each tag with how many members have it" do
    visit unit_members_path(unit)

    within("#member_tag_filters") do
      expect(page).to have_link("Eagle Patrol (2)")
      expect(page).to have_link("Hawk Patrol (1)")
      expect(page).to have_link("NYLT (1)")
    end
  end

  it "shows each member's tags on their card" do
    visit unit_members_path(unit)

    card = find("li.member", text: "Ben Eagleson")
    expect(card).to have_css(".member-tag", text: "Eagle Patrol")
    expect(card).to have_css(".member-tag", text: "NYLT")
  end

  it "shows only the members with the chosen tag" do
    visit unit_members_path(unit)
    click_link "Eagle Patrol (2)"

    expect(page).to have_content("Ada Eagle")
    expect(page).to have_content("Ben Eagleson")
    expect(page).not_to have_content("Cal Hawk")
    expect(page).not_to have_content("Dee Notag")
  end

  it "groups members under each tag, with untagged members last" do
    visit unit_members_path(unit)
    click_link "Group by tag"

    headings = all("section.member-index h2").map { |h| h.text.strip }
    expect(headings).to eq(["Eagle Patrol", "Hawk Patrol", "NYLT", "No tag"])
    expect(find("section.member-index", text: "Hawk Patrol")).to have_content("Cal Hawk")
    expect(find("section.member-index", text: "No tag")).to have_content("Dee Notag")
  end

  it "hides the tag controls when no one is tagged" do
    ActsAsTaggableOn::Tagging.delete_all
    visit unit_members_path(unit)

    expect(page).not_to have_css("#member_tag_filters")
  end
end
