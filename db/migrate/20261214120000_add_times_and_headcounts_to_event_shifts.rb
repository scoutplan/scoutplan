class AddTimesAndHeadcountsToEventShifts < ActiveRecord::Migration[8.2]
  def change
    change_table :event_shifts, bulk: true do |t|
      t.datetime :starts_at
      t.datetime :ends_at
      t.integer :min_headcount_adult
      t.integer :min_headcount_youth
    end
  end
end
