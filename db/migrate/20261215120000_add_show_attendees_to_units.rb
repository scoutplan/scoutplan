# frozen_string_literal: true

# Lets a unit show members who is going to an event. Off by default.
class AddShowAttendeesToUnits < ActiveRecord::Migration[8.0]
  def change
    add_column :units, :show_attendees, :boolean, default: false, null: false
  end
end
