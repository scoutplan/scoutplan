require "rails_helper"

RSpec.describe EventShift, type: :model do
  it "has a valid model" do
    expect(FactoryBot.build(:event_shift)).to be_valid
  end

  let(:event) { FactoryBot.create(:event, status: "published", requires_rsvp: true) }
  let(:unit) { event.unit }

  def local(str)
    Time.use_zone(unit.time_zone) { Time.zone.parse(str) }
  end

  describe "validations" do
    it "needs a name or a start time" do
      expect(event.event_shifts.build).not_to be_valid
      expect(event.event_shifts.build(name: "Setup")).to be_valid
      expect(event.event_shifts.build(starts_at: local("2026-12-19 08:00"))).to be_valid
    end

    it "needs the end after the start" do
      shift = event.event_shifts.build(starts_at: local("2026-12-19 11:00"), ends_at: local("2026-12-19 08:00"))
      expect(shift).not_to be_valid
      expect(shift.errors[:ends_at]).to be_present
    end

    it "rejects negative minimums" do
      expect(event.event_shifts.build(name: "Setup", min_headcount_adult: -1)).not_to be_valid
    end
  end

  describe "#display_name" do
    it "shows the time range, with the name when there is one" do
      shift = event.event_shifts.build(starts_at: local("2026-12-19 08:00"), ends_at: local("2026-12-19 11:00"))
      expect(shift.display_name).to eq("8–11 AM")

      shift.name = "Setup"
      expect(shift.display_name).to eq("Setup (8–11 AM)")
    end

    it "shows both meridians across noon, and minutes when needed" do
      shift = event.event_shifts.build(starts_at: local("2026-12-19 11:30"), ends_at: local("2026-12-19 15:00"))
      expect(shift.display_name).to eq("11:30 AM–3 PM")
    end

    it "falls back to the name for slots without times" do
      expect(event.event_shifts.build(name: "Cleanup").display_name).to eq("Cleanup")
    end
  end

  describe "headcounts" do
    let(:shift) do
      event.event_shifts.create!(starts_at: local("2026-12-19 08:00"), ends_at: local("2026-12-19 11:00"),
                                 min_headcount_adult: 2, min_headcount_youth: 2)
    end
    let(:other_shift) { event.event_shifts.create!(starts_at: local("2026-12-19 11:00")) }

    # An admin responds for everyone: a youth answering for themselves is held as
    # "accepted_pending" until a parent approves, and pending sign-ups don't count.
    let(:leader) { FactoryBot.create(:member, :admin, unit: unit) }

    def rsvp(member_type, response: "accepted", shift_ids: [shift.id])
      member = FactoryBot.create(:unit_membership, unit: unit, member_type: member_type)
      EventRsvp.create!(event: event, unit_membership: member, respondent: leader,
                        response: response, event_shift_ids: shift_ids)
    end

    it "doesn't count a youth's own sign-up until a parent approves it" do
      youth = FactoryBot.create(:unit_membership, unit: unit, member_type: "youth")
      EventRsvp.create!(event: event, unit_membership: youth, respondent: youth,
                        response: "accepted", event_shift_ids: [shift.id])

      expect(shift.youth_headcount).to eq(0)
      expect(shift.youth_needed).to eq(2)
    end

    it "counts only accepted adults and youth signed up for this slot" do
      rsvp("adult")
      rsvp("adult", shift_ids: [shift.id, other_shift.id])
      rsvp("youth")
      rsvp("youth", response: "declined")
      rsvp("youth", shift_ids: [other_shift.id])

      expect(shift.adult_headcount).to eq(2)
      expect(shift.youth_headcount).to eq(1)
      expect(shift.adults_needed).to eq(0)
      expect(shift.youth_needed).to eq(1)
      expect(shift).not_to be_headcount_met
      expect(event.understaffed_shifts).to eq([shift])
    end

    it "is met once each minimum is reached, and more is fine" do
      3.times { rsvp("adult") }
      2.times { rsvp("youth") }

      expect(shift.adults_needed).to eq(0)
      expect(shift).to be_headcount_met
      expect(event.understaffed_shifts).to be_empty
    end

    it "has nothing to meet without minimums" do
      expect(other_shift.requires_headcount?).to be(false)
      expect(other_shift).to be_headcount_met
    end
  end

  describe "saving through the event form" do
    it "creates, orders and ignores blank slot rows" do
      # The events controller runs in the unit's time zone, so the form's local times are read there.
      Time.use_zone(unit.time_zone) do
        event.update!(event_shifts_attributes: {
                        "0" => { name: "", starts_at: "2026-12-19T15:00", ends_at: "2026-12-19T17:00",
                                 min_headcount_adult: "2", min_headcount_youth: "2" },
                        "1" => { name: "", starts_at: "2026-12-19T08:00", ends_at: "2026-12-19T11:00",
                                 min_headcount_adult: "", min_headcount_youth: "" },
                        "2" => { name: "", starts_at: "", ends_at: "" }
                      })
      end

      shifts = event.reload.event_shifts
      expect(shifts.size).to eq(2)
      expect(shifts.map { |s| s.starts_at.in_time_zone(unit.time_zone).hour }).to eq([8, 15])
      expect(shifts.last.min_headcount_adult).to eq(2)
      expect(shifts.first.min_headcount_adult).to be_nil
    end
  end
end
