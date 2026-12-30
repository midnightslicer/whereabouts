# One thing an agent changed through the API, as history. The human who
# owns the agent (`user`) is who did it, in notifications and on the
# boards; `agent_name` only says it went through an agent ("Fed Rex via
# Hermes"). Written by Api::V1 controllers after a successful save, and
# never edited afterwards.
class AgentAction < ApplicationRecord
  belongs_to :household
  belongs_to :user
  belongs_to :api_key, optional: true

  validates :agent_name, presence: true
  validates :action, presence: true

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  # The newest action on a record: { [subject_type, subject_id] => action }.
  def self.by_subject(subject_types, ids)
    where(subject_type: subject_types, subject_id: ids).order(:created_at, :id)
      .index_by { |action| [ action.subject_type, action.subject_id ] }
  end
end
