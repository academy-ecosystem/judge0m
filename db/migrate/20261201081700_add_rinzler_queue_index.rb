class AddRinzlerQueueIndex < ActiveRecord::Migration[6.1]
  def change
    add_index :submissions, [:status_id, :queued_at, :id], name: "index_submissions_on_rinzler_queue"
  end
end
