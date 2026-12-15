# frozen_string_literal: true

require "rails_helper"

describe "Settings > Member Tags", type: :feature do
  let(:unit) { FactoryBot.create(:unit) }
  let(:admin) { FactoryBot.create(:member, :admin, unit: unit) }

  def member(first_name, tags: [])
    user = FactoryBot.create(:user, first_name: first_name, last_name: "Scout", nickname: nil)
    FactoryBot.create(:member, unit: unit, user: user).tap do |m|
      m.tag_list = tags
      m.save!
    end
  end

  before { login_as(admin.user, scope: :user) }

  it "adds a tag to the list before anyone has it" do
    visit unit_member_tags_path(unit)
    fill_in "name", with: "Eagle Patrol"
    click_button "Add tag"

    within("#member_tag_list") { expect(page).to have_content("Eagle Patrol") }
    expect(page).to have_content("0 members")
    expect(unit.reload.member_tag_names).to eq(["Eagle Patrol"])
  end

  it "lists tags already on members, with counts" do
    member("Ada", tags: ["Hawk Patrol"])
    member("Ben", tags: ["Hawk Patrol"])

    visit unit_member_tags_path(unit)

    row = find(".member-tag-row", text: "Hawk Patrol")
    expect(row).to have_content("2 members")
  end

  it "fixes a misspelled tag by renaming it onto the right one" do
    ada = member("Ada", tags: ["Eagle Patrl"])
    ben = member("Ben", tags: ["Eagle Patrol"])

    visit unit_member_tags_path(unit)
    within(".member-tag-row", text: "Eagle Patrl") do
      fill_in "to", with: "Eagle Patrol"
      click_button "Rename"
    end

    expect(ada.reload.tag_list).to eq(["Eagle Patrol"])
    expect(ben.reload.tag_list).to eq(["Eagle Patrol"])
    expect(unit.member_tag_names).to eq(["Eagle Patrol"])
  end

  it "removes a tag from the list and from members" do
    ada = member("Ada", tags: ["NYLT", "Hawk Patrol"])

    page.driver.submit :delete, unit_remove_member_tag_path(unit, name: "NYLT"), {}

    expect(ada.reload.tag_list).to eq(["Hawk Patrol"])
    expect(unit.member_tag_names).to eq(["Hawk Patrol"])
  end

  it "offers the list when editing a member" do
    unit.save_member_tag_names!(["Eagle Patrol"])
    ada = member("Ada")

    visit edit_unit_member_path(unit, ada)

    expect(page).to have_css("#tag_list", text: "Eagle Patrol", visible: :all)
  end

  it "is admin only" do
    plain = FactoryBot.create(:member, unit: unit)
    login_as(plain.user, scope: :user)

    visit unit_member_tags_path(unit)

    expect(page).not_to have_css("#member_tag_list")
    expect(page).not_to have_button("Add tag")
  end

  it "doesn't touch another unit's members" do
    other = FactoryBot.create(:member, :admin)
    other.tag_list = ["Eagle Patrl"]
    other.save!
    member("Ada", tags: ["Eagle Patrl"])

    visit unit_member_tags_path(unit)
    within(".member-tag-row", text: "Eagle Patrl") do
      fill_in "to", with: "Eagle Patrol"
      click_button "Rename"
    end

    expect(other.reload.tag_list).to eq(["Eagle Patrl"])
  end
end
