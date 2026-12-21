# Replace app/controllers/reviewer/committee_controller.rb with this class.
# Assumes the existing ReviewerController round-selection callbacks are installed.
class Reviewer::CommitteeController < ReviewerController
  before_action :add_committee_breadcrumbs
  before_action :require_committee_member
  before_action :fetch_application_reviewer, except: [:index, :criteria, :finalize]

  def index
    ids = @round_reviewers.values.flatten.map(&:application_for_offering_id).uniq
    @committee_reviews = ApplicationReviewer.where(application_for_offering_id: ids, committee_score: true)
                                            .index_by { |review| [review.application_for_offering_id, review.review_round] }
    render action: 'index_scored' if @offering.uses_scored_review?
  end

  def show
    respond_to { |format| format.js }
  end

  def criteria
    redirect_to reviewer_criteria_path
  end

  # Override the inherited scored-review save: its decision setter writes the
  # application-level field before we could create the round decision.
  def update
    return redirect_to(action: 'index', review_round: @review_round) if @application_reviewer.finalized?

    attributes = params.require(:application_reviewer)
                       .permit(:comments, score_attributes: [:id, :score, :comments])
    selected_id = params.dig(:application_reviewer, :application_review_decision_type_id)
    feedback_id = params.dig(:application_reviewer, :feedback_person_id)

    if selected_id.present?
      decision_type = @offering.review_decision_types_for_round(@review_round)
                               .find_by(id: selected_id)
      return render_save_error('Select a valid decision for this round.') unless decision_type
    end

    if feedback_id.present? && !@app.reviewers.in_round(@review_round)
                                         .without_committee_scores.exists?(id: feedback_id)
      return render_save_error('Select a reviewer from this round for feedback.')
    end

    ActiveRecord::Base.transaction do
      @application_reviewer.update!(attributes)

      if selected_id.present?
        decision = @app.review_round_decisions.find_or_initialize_by(review_round: @review_round)
        decision.committee_review = @application_reviewer
        decision.application_review_decision_type_id = decision_type.id
        decision.save!

        # A correction to round 1 must not replace an already-recorded round-2 decision.
        latest_round = @app.review_round_decisions.maximum(:review_round)
        if latest_round == @review_round
          @app.update!(application_review_decision_type_id: decision_type.id)
        end
      end

      # Keep the existing feedback-person field; only the latest decided round owns it.
      if params[:application_reviewer].key?(:feedback_person_id) &&
         (@app.review_round_decisions.maximum(:review_round) || @review_round) == @review_round
        @app.update!(feedback_person_id: feedback_id.presence)
      end
    end

    flash[:notice] = 'Review and scores saved successfully.'
    respond_to do |format|
      format.html { redirect_to action: 'index', review_round: @review_round }
      format.js { render plain: "Review auto-saved at #{Time.now.to_s(:time12)}." }
    end
  rescue ActiveRecord::RecordInvalid => e
    render_save_error(e.record.errors.full_messages.to_sentence)
  end

  def finalize
    if params[:commit]
      @apps.each do |app|
        review = app.reviewers.in_round(@review_round).find_by(committee_score: true)
        review.update(finalized: true) if review&.started_scoring? && !review.finalized?
      end
    end
    label = @review_round > 1 || @available_review_rounds.size > 1 ? " for round #{@review_round}" : ''
    flash[:notice] = "Thank you! Your finalized scores#{label} were submitted."
    redirect_to action: 'index', review_round: @review_round
  end

  protected

  def require_committee_member
    raise ExpoException.new('You are not listed as part of the review committee.') unless @review_committee_member
  end

  def add_committee_breadcrumbs
    add_breadcrumb 'Committee Decisions', review_committee_path
  end

  def fetch_application_reviewer
    @application_reviewer = @app.reviewers.in_round(@review_round)
                                .find_or_create_by!(committee_score: true)
    @application_reviewer.create_scores
  end

  private

  def render_save_error(message)
    flash[:error] = "Could not save your responses: #{message}"
    respond_to do |format|
      format.html { redirect_to review_committee_path(@offering, review_round: @review_round) }
      format.js { render plain: message, status: :unprocessable_entity }
    end
  end
end
