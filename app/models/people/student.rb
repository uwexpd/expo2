# Models a student in the context of EXPo.  Student records are associated with student_1_v records in the UWSDB.
# 
# Note that actual student information is stored in the studentdb models, which connect to UWSDB.  This guarantees that student information is as up-to-date as possible, because we can automatically retrieve student data on a regular basis.  Student models _only_ exist for students that are in the EXPo database, not for every student in the student database.  This is why methods like +find_or_create_by_student_no+ exist to allow an EXPo Student record to be created any time we reference a student.
class Student < Person
  belongs_to :sdb, :class_name => "StudentRecord", :foreign_key => "system_key"  
  validates :student_no, presence: true
  
  has_many :appointments, :foreign_key => "student_id" do
    def today; where("DATE(start_time) = ?", Time.now.to_date); end
  end

  belongs_to :first_generation_pell_eligible, :class_name => "FirstGenerationPellEligible", :foreign_key => "system_key"
  
  attr_accessor :electronic_signature
  
  delegate :class_standing_description, :raw_gpa, :gpa, :institution_name, :majors_list, :minors_list, :minors, :majors, :age, :transfer_student?, :washington_state_resident?, :to => :sdb

  PLACEHOLDER_CODES = %w(fullname formal_fullname firstname lastname his_her him_her he_she email salutation formal_greeting class_standing_description majors_list minors_list institution_name awards_list pipeline_email_stop student_no system_key transfer_student?)
  
  SDB_CACHE_VALIDITY_LENGTH = {
     :name     => 1.month,
     :class_standing  => 1.month,
     :gender     => 1.year,
     :email    => 1.month
   }

   # Checks if the SDB-based contact information for this record is out-of-date by comparing the current +sdb_update_at+
   # with the constants SDB_CACHE_VALIDITY_LENGTH. This method is called during any methods that pull student name or 
   # email information.
   def sdb_update(attr_group)     
     valid_length = SDB_CACHE_VALIDITY_LENGTH[attr_group]
     self.fetch_sdb_updates if valid_length.nil? || sdb_update_at.nil? || Time.now - sdb_update_at > valid_length
   end
   
   def fetch_sdb_updates
     log_with_color "UWSDB Fetch", "Fetching student data update for Student #{self.id}"
     return false if sdb.nil?
     attrs = { 
       :fullname => sws.nil? ? sdb.fullname : (sws.fullname rescue sdb.fullname),
       :firstname => sws.nil? ? sdb.firstname : (sws.firstname rescue sdb.firstname),
       :lastname => sws.nil? ? sdb.lastname : (sws.lastname rescue sdb.lastname),
       :email => sdb.email,
 	     :gender => sdb.s1_gender,
 	     :class_standing_id => sdb.class_standing,
       :sdb_update_at => Time.now
     }
     update!(attrs)
   end   
   
   def sws
     @sws ||= StudentResource.find_by_system_key(system_key, true)
   end

   def pws
    @pws ||= PersonResource.find_full(reg_id)
   end
   
   def reg_id
    if read_attribute(:reg_id).blank?
      @reg_id ||= begin
        StudentResource.find_by_system_key(system_key, false)
      rescue StandardError        
        nil
      end
      update_attribute(:reg_id, @reg_id) if @reg_id.present?
    else
      @reg_id ||= read_attribute(:reg_id)
    end
    @reg_id
  end


   def firstname
     self.sdb_update(:name)
     nickname.blank? ? read_attribute(:firstname) : nickname
   end


   def formal_firstname(include_nickname = false)
     self.sdb_update(:name)
     include_nickname ? "#{read_attribute(:firstname)}#{" (" + nickname + ")" unless nickname.blank?}" : read_attribute(:firstname)
   end

   def firstname_first(formal = true)
     "#{formal ? formal_firstname(true) : read_attribute(:firstname)} #{lastname}"
   end
   
   def lastname
     self.sdb_update(:name)
     read_attribute(:lastname)
   end

   def fullname
     self.sdb_update(:name)
     nickname.blank? ? read_attribute(:fullname) : read_attribute(:fullname) + " (#{nickname})" rescue "(no student record found)"
   end

   def gender
 	  self.sdb_update(:gender)
     read_attribute(:gender)
   end

   def email
     self.sdb_update(:email)
     read_attribute(:email)
   end

   def student_no
     sdb.nil? ? read_attribute('student_no').to_s.rjust(7,'0') : sdb.student_no.to_s.rjust(7,'0')
   end
   
   def current_credits(quarter = Quarter.current_quarter)
    return 0 if sdb.registrations.size < 1
    sr = sdb.registrations.find_by_regis_yr_and_regis_qtr(quarter.year, quarter.quarter_code_id)
    sr.nil? ? 0 : sr.current_credits
  end
  
  def full_time?(quarter = Quarter.current_quarter)
    current_credits(quarter) >= Rails.configuration.constants['credits_required_for_full_time']
  end

  # Returns true if this student is an undergraduate at the University. A student is considered undergraduate if their
  # +class_standing+ is <= 5.
  def undergrad?
    sdb.class_standing <= 5
  end
  
  def class_standing_id
  self.sdb_update(:class_standing)
  read_attribute(:class_standing_id)
  end
  
   # Checks if this student has a valid service-learning risk waiver on file. The valid lifetime is defined in the
  # +service_learning_risk_lifetime+ EXPo constant.
  def valid_service_learning_waiver_on_file?
    return false if service_learning_risk_paper_date.nil?
    return false if Time.now - service_learning_risk_paper_date < 0 # in the future
    return false if Time.now - service_learning_risk_paper_date > ((eval(Rails.configuration.constants[:service_learning_risk_lifetime]) rescue nil) || 3.months)
    true
  end

  # Checks if this student has a valid service learning risk waiver at all, either on paper or digitally. If the student is under
  # age 18, they must have a valid paper waiver on file. If not, check if the +service_learning_risk_date+ is within the lifetime
  # for service-learning risk waivers as defined by the +service_learning_risk_lifetime+ EXPo constant.
  def valid_service_learning_waiver?(unit = nil)
    valid_lifetime = ((eval(Rails.configuration.constants[:service_learning_risk_lifetime]) rescue nil) || 3.months)
    return valid_service_learning_waiver_on_file? if sdb.age < 18
    return false if service_learning_risk_date.nil? and service_learning_risk_paper_date.nil?
    unless service_learning_risk_date.nil?
      return true if Time.now - service_learning_risk_date < valid_lifetime
      return true if unit && unit.abbreviation == 'carlson' && extention_valid_date && service_learning_risk_date < extention_valid_date
    end
    unless service_learning_risk_paper_date.nil?
      return true if Time.now - service_learning_risk_paper_date < valid_lifetime
    end
    false
  end
  
  # Extend risk date to September 1st at the end of each academic year for carlson positions        
  def extention_valid_date
    if service_learning_risk_date_extention?
      if service_learning_risk_date > DateTime.new(service_learning_risk_date.year, 9, 1) 
        DateTime.new(service_learning_risk_date.year.next, 9, 1)
      else  
        DateTime.new(service_learning_risk_date.year, 9, 1)
      end
    end
  end

  # Checks to see if this Student is enrolled in the specified Course.
  def enrolled_in?(course)
    course.all_enrollees.include?(self)
  end
  
  # Given an array of Courses, removes the Courses for which this Student is not enrolled
  def enrolled_in_which?(courses)
    courses.reject {|course| !self.enrolled_in?(course)}
  end
    
  # Returns an array of the Courses that this student is enrolled in for the given quarter. 
  # (Returns actual Course objects, not StudentRegsitrationCourse records)
  # To include courses where this student is force-enrolled as a CourseExtraEnrollee, specify
  # :include_extra_enrollees option as true.
  def enrolled_courses(quarter = Quarter.current_quarter, options = {})
    @registrations ||= {}; @enrolled_courses ||= {}
    @registrations[quarter] ||= sdb.registrations.for(quarter)
    if @registrations[quarter].nil? && !options[:include_extra_enrollees]
      return [] 
    elsif !@registrations[quarter].nil?
      # @enrolled_courses ||= r.courses.enrolled.collect(&:course)
      @enrolled_courses[quarter] ||= @registrations[quarter].courses.eager_load(:course).where("request_status IN ('A','C','R')").collect(&:course)
    end
    if options[:include_extra_enrollees]
      
      if @enrolled_courses[quarter] && options[:remove_old_extra_enrollees]
        for cee in course_extra_enrollees.for(quarter)
          if @enrolled_courses[quarter].include?(cee.course)
            cee.destroy
          end
        end
      end
      
      course = course_extra_enrollees.for(quarter).collect(&:course)
      if @enrolled_courses[quarter]
        @enrolled_courses[quarter] << course
      else
        @enrolled_courses[quarter] = course
      end
      @enrolled_courses[quarter] = @enrolled_courses[quarter].flatten.uniq
    end
    @enrolled_courses[quarter]
  end
    
  # Returns an array of which ServiceLearningCourses a Student is enrolled in for the specified Quarter. If left blank,
  # this defaults to the current quarter. Pass an array of Quarters to do the lookup for each of those quarters.
  def enrolled_service_learning_courses(quarter = Quarter.current_quarter, unit = Unit.find_by_abbreviation("carlson"), options = {})
    quarter = Array(quarter)  # Ensures quarter is always an array
    enrolled_courses_options = options.fetch(:enrolled_courses_options, {}).merge(include_extra_enrollees: true)
    @enrolled_service_learning_courses = []

    quarter.each do |q|
      service_learning_courses = unit.nil? ? q.service_learning_courses : q.service_learning_courses.for_unit(unit)
      enrolled_courses = enrolled_courses(q, enrolled_courses_options)
      extra_courses = extra_service_learning_courses

      @enrolled_service_learning_courses += service_learning_courses.select do |slc|
        (slc.courses.collect(&:course) & enrolled_courses).present? || extra_courses.include?(slc)
      end
    end

    @enrolled_service_learning_courses.uniq
end


  # Tries to find a student based on the parameter passed. If the parameter is numeric, we search by student number. Otherwise, search
  # by UW NetID and then name. Returns an array of the results (or an empty array if nothing is found).
  # 
  # Note: In previous versions, this returned nil when no results were found, instead of an empty array. Changing this may cause problems
  # elsewhere, such as in Admin::StudentsController and ExtraEnrolleesController.
  def self.find_by_anything(q, limit = 10000)
    students = []
    if q.to_s.is_numeric?
      q.to_i == 0 ? students = [] : students = Student.find_by_student_no("#{q}")      
    else
      students << Student.find_by_uw_netid("#{q}") << Student.find_by_name("#{q}", limit)
    end
    return [students] if students.is_a?(Student)
    return [] if students.nil?
    students.flatten.compact.uniq || []
  end

  # @alias for find_or_create_by_student_no
  def self.find_by_student_no(student_no)
    find_or_create_by_student_no(student_no)
  end

  # Find a student by student number and also create a Student record for that student if needed.
  # - Returns a Student object or nil if search fails
  def self.find_or_create_by_student_no(student_no)
    sr = StudentRecord.find_by_student_no(student_no)
    return nil if sr.blank?
    s = Student.find_by_system_key(sr.system_key)
    if s.blank?
      Student.create(:system_key => sr.system_key, :student_no => sr.student_no)
    else
      s
    end
  end
   
  # @alias for find_or_create_by_uw_netid
  def self.find_by_uw_netid(uw_netid)
      find_or_create_by_uw_netid(uw_netid)
  end

  # Find a student by uw_netid and also create a Student record for that student if needed.
  # - Returns a Student object or nil if search fails
  def self.find_or_create_by_uw_netid(uw_netid)
    sr = StudentRecord.find_by_uw_netid(uw_netid)
    return nil if sr.blank?
    s = Student.find_by_system_key(sr.system_key)
    if s.blank?
      Student.create(:system_key => sr.system_key, :student_no => sr.student_no)
    else
      s
    end
  end

  # Find a student by name. This will create a record for every student found in the people table.
  def self.find_by_name(name, limit = 10000)
    sr = StudentRecord.find_by_name(name, limit)
    students = []
    if sr.blank?
      nil
    else
      # sr.each do |s|
      #   students << self.find_or_create_by_student_no(s.student_no)
      # end
      # students
      sr.collect(&:student).flatten
    end
  end
  
  # Returns true if the SDB contact info update has happened since the requested time +t+. 
  # Overrides Person#contact_info_updated_since.
  def contact_info_updated_since(t)
    return false if sdb_update_at.nil?
    t < sdb_update_at
  end
    
  def major_branch_list(join_string = ", ")
    sdb.majors.collect(&:major_branch_name).uniq.join(join_string)
  end

  # FERPA allows the University to release a student’s directory information to anyone unless the student informs the Office of the University Registrar that they do not want directory information released.
  def dir_release
    sdb.dir_release
  end

  # 0 => Seattle, 1=> Bothell, 2 => Tacoma
  # def campus_codes
  #   sdb.majors.collect(&:branch).uniq
  # end
  
  # Add custom filter for active admin ransack
  def self.ransackable_scopes(_auth_object = nil)
    [:student_number_eq, :uw_netid_eq]
  end

  # Make custom filter @alias for find_or_create_by_student_no
  def self.student_number_eq(student_no)
    student = find_or_create_by_student_no(student_no)
    student ? where(id: student.id) : none
  end

  def self.uw_netid_eq(uw_netid)
    student = find_or_create_by_uw_netid(uw_netid)
    student ? where(id: student.id) : none
  end

  protected
  
  def log_with_color(message, detail, message_color = "4;33;1")
    logger.debug { "  \e[#{message_color}m#{message}\e[0m   #{detail}" }
  end

    
end