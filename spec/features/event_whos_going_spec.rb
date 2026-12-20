# frozen_string_literal: true

require "rails_helper"

describe "Who's Going on the event page", type: :feature do
  let(:unit) { FactoryBot.create(:unit) }
  let(:member) { FactoryBot.create(:member, unit: unit) }
  let(:admin) { FactoryBot.create(:member, :admin, unit: unit) }
  let(:event) { FactoryBot.create(:event, :requires_rsvp, unit: unit, allow_youth_rsvps: true) }

  def create_member(first_name, last_name, member_type: "adult")
    user = FactoryBot.create(:user, first_name: first_name, last_name: last_name, nickname: nil)
    FactoryBot.create(:member, unit: unit, user: user, member_type: member_type, allow_youth_rsvps: true)
  end

  def rsvp(first_name, last_name, response, member_type: "adult")
    going = create_member(first_name, last_name, member_type: member_type)
    event.event_rsvps.create!(member: going, response: response, respondent: admin)
  end

  before do
    unit.update!(allow_youth_rsvps: true)
    rsvp("Ada", "Lovelace", "accepted")
    rsvp("Sam", "Scout", "accepted", member_type: "youth")
    rsvp("Dee", "Decliner", "declined")
    # a youth's own RSVP waits for a parent's approval
    pat = create_member("Pat", "Pending", member_type: "youth")
    event.event_rsvps.create!(member: pat, response: "accepted_pending", respondent: pat)
    login_as(member.user, scope: :user)
  end

  it "is hidden unless the unit turns it on" do
    visit unit_event_path(unit, event)

    expect(page).not_to have_css("#whos_going")
  end

  context "when the unit turns it on" do
    before { unit.update!(show_attendees: true) }

    it "lists confirmed adults and youth by first name and last initial" do
      visit unit_event_path(unit, event)

      within("#whos_going") do
        expect(page).to have_css("h5", text: "Adults 1")
        expect(page).to have_content("Ada L.")
        expect(page).to have_css("h5", text: "Youth 1")
        expect(page).to have_content("Sam S.")
        expect(all("h5").map(&:text)).to eq(["Youth 1", "Adults 1"])
      end
    end

    it "lists who's going under each time slot" do
      Time.use_zone(unit.time_zone) do
        day = 3.days.from_now.to_date
        morning = event.event_shifts.create!(starts_at: Time.zone.local(day.year, day.month, day.day, 8),
          ends_at: Time.zone.local(day.year, day.month, day.day, 11))
        afternoon = event.event_shifts.create!(starts_at: Time.zone.local(day.year, day.month, day.day, 15),
          ends_at: Time.zone.local(day.year, day.month, day.day, 17))
        event.event_rsvps.joins(unit_membership: :user).find_by(users: {first_name: "Ada"})
          .update!(event_shift_ids: [morning.id, afternoon.id])
        event.event_rsvps.joins(unit_membership: :user).find_by(users: {first_name: "Sam"})
          .update!(event_shift_ids: [afternoon.id])
      end

      visit unit_event_path(unit, event)

      groups = all("#whos_going .whos-going-group")
      expect(groups.map { |g| g.find("h4").text }).to eq(["8–11 AM", "3–5 PM"])
      expect(groups[0]).to have_content("Ada L.")
      expect(groups[0]).not_to have_content("Sam S.")
      expect(groups[1]).to have_content("Ada L.")
      expect(groups[1]).to have_content("Sam S.")
    end

    it "leaves out declines and RSVPs still waiting for a parent's approval" do
      visit unit_event_path(unit, event)

      within("#whos_going") do
        expect(page).not_to have_content("Dee")
        expect(page).not_to have_content("Pat")
      end
    end
  end
end

describe "turning on Who's Going", type: :request do
  let(:unit) { FactoryBot.create(:unit) }

  it "lets an admin turn it on from Policies" do
    admin = FactoryBot.create(:member, :admin, unit: unit)
    login_as(admin.user, scope: :user)

    patch "/u/#{unit.to_param}", params: {unit: {show_attendees: "true"}}

    expect(unit.reload.show_attendees).to be(true)
  end

  it "refuses a plain member" do
    member = FactoryBot.create(:member, unit: unit)
    login_as(member.user, scope: :user)

    patch "/u/#{unit.to_param}", params: {unit: {show_attendees: "true"}}

    expect(unit.reload.show_attendees).to be(false)
  end
end
