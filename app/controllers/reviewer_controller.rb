class ReviewerController < ApplicationController
  before_action :fetch_offering
  before_action :fetch_person, :fetch_review_committee_member, :fetch_apps,
                except: [:ferpa_reminder, :ferpa_statement]
  before_action :select_review_round,
                only: [:index, :show, :update, :finalize, :view, :transcript,
                       :composite_report, :multi_composite_report]
  before_action :fetch_app,
                except: [:index, :criteria, :extra_instructions, :finalize,
                         :multi_composite_report, :ferpa_reminder, :ferpa_statement]
  before_action :fetch_application_reviewer,
                only: [:show, :update, :view, :composite_report, :transcript]
  before_action :check_reviewer_ferpa_reminder_date,
                except: [:ferpa_reminder, :ferpa_statement]
  before_action :initialize_breadcrumbs

  def index
    @apps = @application_reviewers.map(&:application_for_offering).sort_by(&:fullname)
    render action: 'index_scored' if @offering.uses_scored_review?
  end

  def show
    add_breadcrumb @app.fullname
    @application_reviewer.create_scores unless @viewing_past_app

    if params[:section]
      raise ExpoException.new('This section is not available for past applications.') if @viewing_past_app
      raise ExpoException.new('This section is not available in round 2.') if @review_round > 1

      render partial: "admin/apply/section/#{params[:section]}",
             locals: { audience: :reviewer }
      return
    end

    render action: 'show_scored' if @offering.uses_scored_review?
  end

  def transcript
  end

  def composite_report    
    if params[:include]
      parts = params[:include].keys.map(&:to_sym)
      file = @app.composite_report(@application_reviewer).pdf(parts)
      unless file.is_a?(String)
        flash[:error] = "Sorry, but there was an error creating the file. (#{file.inspect})"
        redirect_to action: 'show', id: @app.id, review_round: @review_round and return
      end
      send_file file, disposition: 'attachment', type: 'application/pdf' unless file.nil?
    else
      flash[:error] = 'You have to identify which parts of the application to include.'
      redirect_to action: 'show', id: @app.id, review_round: @review_round
    end
  end

  def multi_composite_report
    unless params[:include].present? && %w[pdf zip].include?(params[:report_format])
      flash[:error] = 'Select packet parts and a PDF or ZIP format.'
      return redirect_to action: 'index', review_round: @review_round
    end

    parts = params[:include].keys.map(&:to_sym)
    report = MultiApplicationCompositeReport.new(@offering, @apps.sort_by(&:fullname), parts)
    report.review_round = @review_round
    report.review_committee_member = @review_committee_member if @review_committee_member
    report.offering_reviewer = @offering_reviewer if @offering_reviewer
    file = report.generate!(params[:report_format].to_sym)

    unless file.is_a?(String)
      flash[:error] = "Sorry, but there was an error creating the file. (#{file.inspect})"
      return redirect_to action: 'index', review_round: @review_round
    end

    send_file file, disposition: 'attachment', type: "application/#{params[:report_format]}"
  end

  def view
    if params[:file]
      file = @app.files.find(params[:file])
      filepath = file.file.filepath
      filename = file.public_filename
    elsif params[:mentor]
      letter = @app.mentors.find(params[:mentor])
      filepath = letter.letter.filepath
      filename = letter.public_filename
    end
    disposition = params[:disposition] == 'inline' ? 'inline' : 'attachment'
    send_file(filepath, filename: filename, disposition: disposition, x_sendfile: true) unless filepath.nil?
  end

  def criteria
    render action: 'criteria'
  end

  def extra_instructions
    render action: 'extra_instructions'
  end

  def ferpa_reminder
    @offering = Offering.find(params[:offering])
    if request.post? && params[:commit]
      @current_user.update(ferpa_reminder_date: Time.now)
      redirect_path = params[:return_to].present? ? params[:return_to] : reviewer_path(@offering)
      return redirect_to redirect_path
    end
  end

  def ferpa_statement
    @offering = Offering.find(params[:offering]) if params[:offering]
    add_breadcrumb 'FERPA Reminder', reviewer_ferpa_reminder_path(@offering)
  end

  def update
    if params[:application_reviewer]
      return redirect_to(action: 'index', review_round: @review_round) if @application_reviewer.finalized?

      if @review_round > 1 &&
         (params[:application_reviewer].key?(:application_review_decision_type_id) ||
          params[:application_reviewer].key?(:feedback_person_id) ||
          params[:application_reviewer].key?(:committee_score))
        raise ExpoException.new('Round-2 committee decisions need a round-specific save action.')
      end

      if @application_reviewer.update(application_reviewer_params)
        flash[:notice] = 'Review and scores saved successfully.'
        respond_to do |format|
          format.html { return redirect_to action: 'index', review_round: @review_round }
          format.js { return render plain: "Review auto-saved at #{Time.now.to_s(:time12)}." }
        end
      else
        flash[:error] = 'Could not save your responses.'
      end
    end

    if params[:application_for_offering]
      raise ExpoException.new('Round-2 application decisions require a round-specific save action.') if @review_round > 1

      @app.set_status 'reviewed' unless @app.reviewed? && @app.passed_status?('reviewed')
      @app.attributes = application_for_offering_params
      if @app.save
        flash[:notice] = 'Decision and comments saved.'
        return redirect_to action: 'index', review_round: @review_round
      else
        flash[:error] = 'Could not save your decision or comments.'
      end
    end

    render action: (@offering.uses_scored_review? ? 'show_scored' : 'show')
  end

  def finalize
    if params[:commit]
      @application_reviewers.each do |review|
        review.update(finalized: true) if review.started_scoring? && !review.finalized?
      end
    end
    show_round = @review_round > 1 || @available_review_rounds.to_a.size > 1
    round_label = show_round ? " for round #{@review_round}" : ''
    flash[:notice] = "Thank you! Your finalized scores#{round_label} were submitted."
    redirect_to action: 'index', review_round: @review_round
  end

  protected

  def fetch_person
    # Do not trust params[:reviewer] to select somebody else's score cards.
    @person = @current_user.person
  end

  def fetch_offering
    @offering = Offering.find(params[:offering])
  end

  def fetch_review_committee_member
    return if @offering.review_committee.nil?

    @review_committee_member = @offering.review_committee.members.find_by_person_id(@person)
    raise ExpoException.new('You are not listed as part of the review committee for that award process.') unless @review_committee_member
  end

  def fetch_apps
    if @review_committee_member
      @application_reviewers = @review_committee_member.application_reviewers.for(@offering).to_a
    else
      @offering_reviewer = @person.offering_reviewers.find_by_offering_id(@offering)
      raise ExpoException.new('You are not a reviewer for that offering.') unless @offering_reviewer

      @application_reviewers = @offering_reviewer.application_reviewers.to_a.select do |review|
        review.application_for_offering.offering_id == @offering.id
      end
    end
    raise ExpoException.new('You do not have any applications assigned to you to review.') if @application_reviewers.empty?

    @apps = @application_reviewers.map(&:application_for_offering)
  end

  def select_review_round
    @available_review_rounds = @application_reviewers.map(&:review_round).uniq.sort
    @round_reviewers = @application_reviewers.group_by(&:review_round) if action_name == 'index'
    if @available_review_rounds.size > 1 &&
       [:show, :update, :view, :transcript, :composite_report].include?(action_name.to_sym) &&
       params[:review_round].blank?
      raise ExpoException.new('Select a review round before opening this application.')
    end

    requested = if params[:review_round].present?
                  Integer(params[:review_round], exception: false)
                else
                  @available_review_rounds.include?(1) ? 1 : @available_review_rounds.first
                end
    raise ExpoException.new('You are not assigned to that review round.') unless @available_review_rounds.include?(requested)

    @review_round = requested
    @application_reviewers = @application_reviewers.select { |review| review.review_round == @review_round }
    @apps = @application_reviewers.map(&:application_for_offering)
  end

  def fetch_app
    @app = ApplicationForOffering.find(params[:id])
    return if @apps.include?(@app)

    if [:show, :view, :transcript].include?(action_name.to_sym) &&
       @app.offering_id != @offering.id &&
       @review_committee_member&.ok_to_view_past_application?(@app)
      @viewing_past_app = true
      return
    end

    raise ExpoException.new('You are not allowed to view that application in this round.')
  end

  def fetch_application_reviewer
    return if @viewing_past_app

    @application_reviewer = @application_reviewers.find do |review|
      review.application_for_offering_id == @app.id
    end
    raise ExpoException.new('You are not assigned to review that application in this round.') unless @application_reviewer

    if @application_reviewer.finalized?
      flash[:notice] = 'This review has already been finalized. You can view it but cannot submit any changes.'
    end
  end

  def initialize_breadcrumbs
    add_breadcrumb 'Reviewer Interface', reviewer_path(@offering)
    add_breadcrumb @offering.title
  end

  def check_reviewer_ferpa_reminder_date
    if @current_user && session[:vicarious_user].blank?
      if @current_user.ferpa_reminder_date.nil? || @current_user.ferpa_reminder_date < 3.months.ago
        redirect_to reviewer_ferpa_reminder_path(@offering, return_to: request.fullpath) and return
      end
    end
  end

  private

  def application_reviewer_params
    permitted = [:finalized, :comments]
    if @review_round == 1
      permitted += [:application_review_decision_type_id, :feedback_person_id, :committee_score]
    end
    params.require(:application_reviewer).permit(*permitted,
      score_attributes: [:id, :score, :comments])
  end

  def application_for_offering_params
    params.require(:application_for_offering).permit(
      :application_review_decision_type_id, :feedback_person_id, :review_committee_notes
    )
  end
end
