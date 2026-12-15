# frozen_string_literal: true

require "rails_helper"

describe "draft events are marked in the schedule", type: :request do
  let(:admin) { FactoryBot.create(:member, :admin) }
  let(:unit) { admin.unit }
  let!(:draft) do
    FactoryBot.create(:event, unit: unit, title: "Klondike Derby", status: "draft",
                              starts_at: 3.days.from_now, ends_at: 3.days.from_now + 2.hours)
  end
  let!(:published) do
    FactoryBot.create(:event, unit: unit, title: "Troop Meeting", status: "published",
                              starts_at: 4.days.from_now, ends_at: 4.days.from_now + 2.hours)
  end

  before { login_as(admin.user, scope: :user) }

  it "badges drafts on the agenda list" do
    get list_unit_events_path(unit)

    expect(response.body).to include("Klondike Derby")
    expect(response.body).to include("leaders only")
    expect(response.body.scan("leaders only").size).to eq(1)
  end

  it "badges drafts on the calendar" do
    get calendar_unit_events_path(unit, year: draft.starts_at.year, month: draft.starts_at.month)

    expect(response.body).to include("Klondike Derby (Draft: only admins and organizers can see this event)")
    expect(response.body).not_to include("Troop Meeting (Draft")
  end
end
