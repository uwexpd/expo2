# Models a course identified in the Student DB Time Schedule.
# 
# The course can have _registrants_ and _extra_enrollees_. Extra enrollees are Students who have been identified by program staff as being enrolled in this Course. This is useful because our copy of the Student DB has a 24-hour delay, so if a student registers for a course and then tries to immediately register for a service learning opportunity (for instance), EXPo will not show them as a registrant.
class Course < StudentInfo
  self.table_name = "sec.time_schedule"
  self.primary_keys = :ts_year, :ts_quarter, :course_branch, :course_no, :dept_abbrev, :section_id
  
  has_many :service_learning_course_courses
  has_many :service_learning_courses, through: :service_learning_course_courses
  has_many :course_extra_enrollees, foreign_key: [:ts_year, :ts_quarter, :course_branch, :course_no, :dept_abbrev, :section_id]
  has_many :extra_enrollees, through: :course_extra_enrollees, :source => :person
  has_many :course_meeting_times, foreign_key: [:ts_year, :ts_quarter, :course_branch, :course_no, :dept_abbrev, :section_id]

  # https://registrar.washington.edu/classrooms/course-modes/
  # A – Asynchronous Online courses will now be flagged as ‘A’
  # O –Synchronous Online courses will now be flagged as ‘O’
  # B – Hybrid courses will still be flagged as ‘B’
  COURSE_MODE_ASYNC  = "A".freeze
  COURSE_MODE_SYNC   = "O".freeze
  COURSE_MODE_HYBRID = "B".freeze
  COURSE_MODE_INPERSON = "IP".freeze # We made this code up to present the info, not from SDB codes

  def <=>(o)
    short_title <=> o.short_title
  end

  def quarter
    Quarter.find_easily(ts_quarter, ts_year)
  end

  # This is for Givepulse crn as a uniqe key combined with quater abbrev as "EDUC401A"
  def abbrev
    "#{dept_abbrev}#{course_no}#{section_id}".gsub(" ", "")
  end

  # Fetches the Department that this Course belongs to. We can't make this a normal association because the student DB doesn't store the
  # Department primary key ("dept_code") in the Time Schedule. (Why not? Nobody knows!)
  def department
    curriculum.department
  end

  # Fetches the Curriculum that this Course belongs to.
  def curriculum
    Curriculum.valid_for(Quarter.find_easily(ts_quarter, ts_year)).find_by_curric_abbr(dept_abbrev)
  end

  # Provides a short title of the class, e.g. AES 150.
  def short_title
    "#{dept_abbrev.to_s.strip} #{course_no.to_s.strip} #{section_id.to_s.strip}"
  end
  
  # Provides the full title of the course in titleized format, e.g. American Ethnic Studies 150.
  def full_title
    "#{curriculum.full_name rescue nil || dept_abbrev.to_s.strip} #{course_no.to_s.strip} #{section_id.to_s.strip}"
  end.to_s

  def course_resource
    return @course_resource if defined?(@course_resource)

    quarter = QuarterCode.find_by(id: ts_quarter)&.name&.upcase
    dept    = dept_abbrev.to_s.strip
    return @course_resource = nil if quarter.blank? || dept.blank? || ts_year.blank? || course_no.blank?

    @course_resource = CourseResource.find_by_course(ts_year.to_s, quarter, dept, course_no.to_s)
  end

  def course_description
      course_resource&.course_description
  end
  
  def course_title
    read_attribute(:course_title)&.strip
  end

  def course_title_long
    course_resource&.title_long
  end

  def course_college
    course_resource&.course_college    
  end

  # Returns 'Graduate' if course_no >= 500, else 'Undergraduate'. For Collobratory use
  def course_level
    return 'Graduate' if course_no.present? && course_no >= 500
    'Undergraduate'
  end

  def instructors
    course_meeting_times
        .flat_map { |mt| mt.course_instructors.map(&:instructor) }
        .compact
        .uniq
  end
  
  # Tries to parse a string into dept_abbrev, course_no, and section_id
  def self.match(abbrev)
    abbrev.match /^([\w\W\s]{0,10})\s*(\d{3})\s*(\w{0,2})/
  end
  
  # Finds the first matching course in the given quarter (defaults to the current quarter).
  def self.find_by_short_title(short_title, quarter = Quarter.current_quarter)
    match_data = self.match(short_title.to_s.strip)
    return nil unless match_data

    dept_abbrev, course_no, section_id = match_data.captures.map(&:strip)
    return nil if dept_abbrev.blank? || course_no.blank? || section_id.blank?

    find_all_by_short_title(
      dept_abbrev,
      course_no,
      [quarter],
      section_id: section_id
    ).first
  end

  # Finds all valid courses that exist for the given dept_abbrev, course_no in the given quarter(s). For instance,
  # use this method to find all "BIOL 499" courses in 2009-2010. This will search through each quarter and return an array
  # of all course sections that are valid in all course branches. Specify an optional section_id option to limit just to
  # that section ID.
  def self.find_all_by_short_title(dept_abbrev, course_no, quarters, extra_conditions = {})
    quarters = Array(quarters)

    extra_conditions = extra_conditions.dup
    extra_conditions.delete(:section_id) if extra_conditions[:section_id].blank?

    results = []

    quarters.each do |quarter|
      [0, 1, 2].each do |course_branch|
        conditions = {
          ts_year: quarter.year,
          ts_quarter: quarter.quarter_code_id,
          dept_abbrev: dept_abbrev.upcase,
          course_no: course_no,
          course_branch: course_branch,
          delete_flag: ''
        }.merge(extra_conditions)

        results << where(conditions).to_a
      end
    end

    results.flatten.uniq
  end
  
  # Returns an array of StudentRegistrationCourse records who are registered for this Course. We do this by searching through the
  # registration_courses table and find any records that match this course and have a request_status of either A(dd), C(hange) or
  # R(e-register).
  def registrants
    @registrants ||= StudentRegistrationCourse
                  .includes(:student_record)
                  .joins(:student_record)
                  .where(
                    "regis_yr = ? AND regis_qtr = ? AND sln = ? AND (request_status IN (?))",
                    ts_year, ts_quarter, sln, ['A', 'C', 'R']
                  )
                  .order(:student_name)
  end
  
  def registrants_count
    @registrants_count ||= StudentRegistrationCourse.where("regis_yr = ? AND regis_qtr = ? AND sln = ? AND (request_status = 'A' OR request_status = 'C' OR request_status = 'R')",
                                                    ts_year, ts_quarter, sln).count
  end
  
  # Returns the full group of Students who are enrolled or registered for this class, both officially in the SDB and unofficially
  # by program staff.
  def all_enrollees
    @all_enrollees ||= (registrants.collect{|r| r.student unless r.student_record.nil? }.flatten + extra_enrollees).uniq
  end
  
  # Returns the count of Students who are enrolled or registered for this class (the same set return by all_enrollees).
  def all_enrollee_count
    @all_enrollee_count = 0
    @all_enrollee_count += registrants_count
    @all_enrollee_count += course_extra_enrollees.count
  end
  
  # Returns true if the Student is enrolled in the course. By default, this includes extra_enrollees, but you can include only
  # officially-enrolled students by specifying +false+ for the :include_extra_enrollees option.
  def enrolls?(student, options = {})
    options = {:include_extra_enrollees => true}.merge(options)
    return true if !StudentRegistrationCourse.find(:all, 
                                        :conditions => ["regis_yr = ? AND regis_qtr = ? AND sln = ? AND system_key = ? AND
                                        (request_status = 'A' OR request_status = 'C' OR request_status = 'R')",
                                        ts_year, ts_quarter, sln, student.system_key]).empty?
    return true if options[:include_extra_enrollees] == true && extra_enrollees.include?(student)
    false
  end

  # Returns true if +ts_research+ is +YES+
  def research_course?
    ts_research?
  end

  # Returns true if +ts_service+ is +YES+
  def service_course?
    ts_service?
  end

  # Returns true if this course has a joint-listed course specified.
  def joint_listed?
    !joint_listed_with.nil?
  end
  
  # Returns true if +delete_flag+ is "+@+"
  def withdrawn?
    delete_flag == "@"
  end

  # Returns the abbreviation of the joint-listed course or nil if the "with_" fields are blank.
  def joint_listed_with
    return nil if with_branch.zero? && with_dept_abbrev.to_s.strip.blank? && with_course_no.zero?
    "#{with_dept_abbrev.to_s.strip} #{with_course_no.to_s.strip} #{with_section_id.to_s.strip}"
  end

  # Returns true if this class meets on Monday
  def monday?;    day_of_week.include?("M");  end
  def tuesday?;   day_of_week.include?("T");  end
  def wednesday?; day_of_week.include?("W");  end
  def thursday?;  day_of_week.include?("R");  end
  def friday?;    day_of_week.include?("F");  end
  def saturday?;  false;                      end
  def sunday?;    false;                      end
  
  # Returns true if this class is in session during the time-of-day specified. You can pass an actual Time object (only
  # the time portion will be used in the comparison) or a string like "1:30 pm" or "13:30" or "1330".
  # Pass a second parameter as an ending_time to evaluate a range of time (optional).
  def meets_at_time?(start_t, end_t = nil)
    start_time = Time.parse(sdb_course_convert_time(starting_time.clone).to_s.insert(-3, ":"))
    end_time = Time.parse(sdb_course_convert_time(ending_time.clone).to_s.insert(-3, ":"))
    if end_t
      user_range = (parse_to_time(start_t).to_i..parse_to_time(end_t).to_i)
      (start_time.to_i..end_time.to_i).step(60) do |m|
        return true if user_range.include?(m)
      end
      false
    else
      (start_time..end_time).include?(parse_to_time(start_t))
    end
  end
  
  # Returns true if this class is scheduled to meet at the DateTime specified. Pass a second parameter as an ending_time to
  # evaluate a range of time (optional).
  def meets_at?(start_time, end_time = nil)
    raise Exception.new("Invalid date object") unless start_time.is_a?(Time) || start_time.is_a?(DateTime)
    return false unless quarter.sdb.include?(start_time) # are we even in the right quarter?
    return false unless instance_eval("#{start_time.strftime("%A").downcase}?")
    meets_at_time?(start_time, end_time)
  end


  def prerequisites
     CoursePrerequisite.where(course_branch: self.course_branch, department_abbrev: self.dept_abbrev,course_number: self.course_no)
  end

  # Returns: "A", "O", "B", or "IP"
  # Course Modality
  # A - Online Asynchronous - Students and instructors always interact with others and engage course materials asynchronously. While there are no regularly-scheduled, required synchronous class meetings, students are expected to meet all assignment deadlines and may be asked to schedule occasional, brief synchronous one-on-one check-in meetings with the instructors.
  # B - Hybrid - Some, but not all, required class meetings occur in a physical classroom. When not meeting in the physical classroom, students and instructors will attend class online, either through required synchronous sessions or required asynchronous activities.
  # O - Online - For UWB and UWS sections: Online. Students and instructors interact online using applications such as Zoom.
  # O - Online - For UWT sections: Online Synchronous. Students and instructors interact online synchronously through regularly-scheduled, required meetings using applications such as Zoom. Students should also expect to interact with others and engage course materials asynchronously.
  def course_mode
    return COURSE_MODE_HYBRID if hybrid?

    if online_section?
      # ts_dl_cal_type: 1 = synchronous, 3 = asynchronous
      return COURSE_MODE_ASYNC if ts_dl_cal_type.to_i == 3
      return COURSE_MODE_SYNC  if ts_dl_cal_type.to_i == 1

      # If marked online but missing/unknown calendar type:
      # choose a policy. Defaulting to "O" matches “select O for all online” guidance.
      return COURSE_MODE_SYNC
    end

    COURSE_MODE_INPERSON
  end

  def class_time
    days = day_of_week.to_s.strip.gsub(/\s+/, " ")
    start = display_time_from_sdb(starting_time)
    finish = display_time_from_sdb(ending_time)

    parts = []
    parts << days if days.present?
    parts << "#{start}–#{finish}" if start.present? && finish.present?
    parts.join(" ")
  end

  def class_type
    case course_mode
    when "IP"
      "Traditional"
    when "A", "O"
      "Online"
    when "B"
      "Hybrid"
    else
      nil
    end
  end

  private
  
  # Parse an unformatted time into a valid time object. Accepts:
  # 
  # * Ruby Time objects
  # * Strings like "11:30" or "0120"
  # * Numbers like 1020 or 0215
  # 
  # Remember that you need to provide 24-hour times to this method. If you need to convert an SDB-style time to
  # 24-hour time, use #sdb_course_convert_time first.
  def parse_to_time(t)
    if t.is_a?(Time)
      t = Time.parse(t.to_s(:time))
    elsif t.is_a?(String) && t.include?(":")
      t = Time.parse(t)
    elsif t.is_a?(String)
      t = Time.parse(t.insert(-3, ":"))
    elsif t.is_a?(Numeric)
      t = Time.parse(t.to_s.insert(-3, ":"))
    else
      raise Exception.new("Invalid parameter")
    end
  end
  
  # The SDB does not store times as AM or PM, so this method infers as such:
  # * times between 0100 and 0430 are always converted to PM
  # * times between 0430 and 1159 are converted to PM only if +pm_flag+ == "P"
  # * times between 1200 and 1259 are converted to PM
  def sdb_course_convert_time(t)
    t = t.to_i
    if (100..430).include?(t)
      t = t + 1200
    elsif (430..1159).include?(t)
      t = t + 1200 if pm_flag.strip == "P"
    elsif (1200..1259).include?(t)
      t = t + 1200
    end
    t
  end

  def display_time_from_sdb(raw)
    return nil if raw.blank?

    converted = sdb_course_convert_time(raw)   # returns numeric-ish like 1330/1520
    t = parse_to_time(converted)              # returns a Time
    t.strftime("%-I:%M %p")                   # "1:30 PM"
  rescue StandardError
    nil
  end

  def hybrid?
    online_learn_type.to_i == 20
  end

  # “Completely online” is accompanied by dist_learn_type=3 per your spec.
  # Keep permissive to handle imperfect upstream data.
  def online_section?
    online_learn_type.to_i == 10 || dist_learn_type.to_i == 3
  end
  
end
