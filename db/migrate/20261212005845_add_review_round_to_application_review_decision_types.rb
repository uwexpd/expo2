class AddReviewRoundToApplicationReviewDecisionTypes < ActiveRecord::Migration[6.1]
  def change
    add_column :application_review_decision_types, :review_round, :integer
    add_index :application_review_decision_types, [:offering_id, :review_round],
              name: 'idx_review_decision_types_offering_round'
  end
end