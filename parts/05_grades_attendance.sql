-- Part 5 of 6 - Grades, attendance and inference control. Author: Basant Saleh
-- Course sections: 3.4 GRADES; 3.5 ATTENDANCE; 4.2 Inference Control (query set size)

CREATE OR ALTER PROCEDURE dbo.usp_GetGrades
    @Username NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20), @Clearance INT, @StudentID INT;
    SELECT @Role=[Role], @Clearance=ClearanceLevel, @StudentID=StudentID
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;

    IF @Role IS NULL THROW 53510, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor',N'Student')
        THROW 53511, 'This role cannot view grades.', 1;

    IF @Role=N'Student'
    BEGIN
        IF @Clearance<1 THROW 53512, 'Confidential clearance is required.', 1;
        OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
        SELECT P.GradeID,C.CourseName,
               TRY_CONVERT(DECIMAL(5,2),CONVERT(NVARCHAR(30),DecryptByKey(P.PublishedValue_Encrypted))) AS GradeValue,
               P.PublishedAt AS DatePublished
        FROM dbo.PublishedGrades P
        JOIN dbo.Course C ON C.CourseID=P.CourseID
        WHERE P.StudentID=@StudentID AND P.ClassificationLevel<=@Clearance;
        CLOSE SYMMETRIC KEY SRMS_AES_Key;
        RETURN;
    END;

    IF @Clearance<2 THROW 53513, 'Secret clearance is required.', 1;
    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    SELECT G.GradeID,S.FullName,C.CourseName,
           TRY_CONVERT(DECIMAL(5,2),CONVERT(NVARCHAR(30),DecryptByKey(G.GradeValue_Encrypted))) AS GradeValue,
           G.DateEntered,G.IsPublished
    FROM dbo.Grades G
    JOIN dbo.Student S ON S.StudentID=G.StudentID
    JOIN dbo.Course C ON C.CourseID=G.CourseID
    WHERE G.ClassificationLevel<=@Clearance
      AND (@Role=N'Admin' OR EXISTS
          (SELECT 1 FROM dbo.Users U
           JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
           WHERE U.Username=@Username AND CA.CourseID=G.CourseID));
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_PublishGrade
    @Username NVARCHAR(50), @GradeID INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20),@Clearance INT,@StudentID INT,@CourseID INT,@EncryptedValue VARBINARY(MAX);
    SELECT @Role=[Role],@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Role IS NULL THROW 53730, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor') THROW 53731, 'Only Admin or Instructor can publish grades.', 1;
    IF @Clearance<>2 THROW 53732, 'Secret clearance is required.', 1;

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    SELECT @StudentID=StudentID,@CourseID=CourseID,
           @EncryptedValue=EncryptByKey(Key_GUID(N'SRMS_AES_Key'),
               CONVERT(NVARCHAR(30),DecryptByKey(GradeValue_Encrypted)))
    FROM dbo.Grades
    WHERE GradeID=@GradeID AND IsPublished=1 AND ClassificationLevel=2;
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
    IF @StudentID IS NULL THROW 53733, 'Grade not found or not published.', 1;
    IF @Role=N'Instructor' AND NOT EXISTS
       (SELECT 1 FROM dbo.Users U JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
        WHERE U.Username=@Username AND CA.CourseID=@CourseID)
        THROW 53734, 'Instructor may publish only grades for assigned courses.', 1;

    IF EXISTS(SELECT 1 FROM dbo.PublishedGrades WHERE GradeID=@GradeID)
        UPDATE dbo.PublishedGrades
        SET PublishedValue_Encrypted=@EncryptedValue,PublishedAt=SYSDATETIME()
        WHERE GradeID=@GradeID;
    ELSE
        INSERT dbo.PublishedGrades(GradeID,StudentID,CourseID,PublishedValue_Encrypted)
        VALUES(@GradeID,@StudentID,@CourseID,@EncryptedValue);
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_AddGrade
    @Username NVARCHAR(50), @StudentID INT, @CourseID INT,
    @GradeValue DECIMAL(5,2), @IsPublished BIT=0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Role NVARCHAR(20), @Clearance INT, @GradeID INT;
    SELECT @Role=[Role],@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Role IS NULL THROW 53720, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor') THROW 53721, 'Only Admin or Instructor can enter grades.', 1;
    IF @Clearance<>2 THROW 53722, 'Secret clearance is required.', 1;
    IF @GradeValue<0 OR @GradeValue>100 THROW 53723, 'Grade must be between 0 and 100.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Student WHERE StudentID=@StudentID)
        THROW 53724, 'Student does not exist.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Course WHERE CourseID=@CourseID)
        THROW 53725, 'Course does not exist.', 1;
    IF @Role=N'Instructor' AND NOT EXISTS
       (SELECT 1 FROM dbo.Users U JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
        WHERE U.Username=@Username AND CA.CourseID=@CourseID)
        THROW 53726, 'Instructor may enter grades only for assigned courses.', 1;

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    INSERT dbo.Grades(StudentID,StudentID_Encrypted,CourseID,GradeValue_Encrypted,
                      IsPublished,EnteredBy,ClassificationLevel)
    VALUES(@StudentID,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(20),@StudentID)),
           @CourseID,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(30),@GradeValue)),
           @IsPublished,@Username,2);
    SET @GradeID=CONVERT(INT,SCOPE_IDENTITY());
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
    IF @IsPublished=1 EXEC dbo.usp_PublishGrade @Username=@Username,@GradeID=@GradeID;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetCourseAverage
    @Username NVARCHAR(50), @CourseID INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20),@Clearance INT,@N INT,@Avg DECIMAL(5,2);
    SELECT @Role=[Role],@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Role IS NULL THROW 53740, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor') THROW 53741, 'Only Admin or Instructor can request statistics.', 1;
    IF @Clearance<2 THROW 53742, 'Secret clearance is required.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Course WHERE CourseID=@CourseID)
        THROW 53743, 'Course does not exist.', 1;
    IF @Role=N'Instructor' AND NOT EXISTS
       (SELECT 1 FROM dbo.Users U JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
        WHERE U.Username=@Username AND CA.CourseID=@CourseID)
        THROW 53744, 'Instructor may view statistics only for assigned courses.', 1;

    SELECT @N=COUNT(DISTINCT StudentID)
    FROM dbo.Grades WHERE CourseID=@CourseID AND IsPublished=1;
    IF @N<3 THROW 53745, 'Inference Control: minimum group size is 3 distinct students.', 1;

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    SELECT @Avg=AVG(TRY_CONVERT(DECIMAL(5,2),CONVERT(NVARCHAR(30),DecryptByKey(GradeValue_Encrypted))))
    FROM dbo.Grades WHERE CourseID=@CourseID AND IsPublished=1;
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
    SELECT @CourseID AS CourseID,@N AS StudentCount,@Avg AS AverageGrade;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_SetAttendance
    @Username NVARCHAR(50),
    @StudentID INT,
    @CourseID INT,
    @Status BIT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Role NVARCHAR(20), @Clearance INT, @NewAttendanceID INT;
    SELECT @Role=[Role],@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;

    IF @Role IS NULL THROW 53701, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor',N'TA')
        THROW 53702, 'Role cannot manage attendance.', 1;
    IF @Clearance<>2
        THROW 53703, 'Secret clearance is required to manage attendance.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Student WHERE StudentID=@StudentID)
        THROW 53704, 'Student does not exist.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Course WHERE CourseID=@CourseID)
        THROW 53705, 'Course does not exist.', 1;
    IF @Role=N'TA' AND NOT EXISTS
       (SELECT 1 FROM dbo.CourseAssignments WHERE CourseID=@CourseID AND TAUsername=@Username)
        THROW 53706, 'TA may manage attendance only in assigned courses.', 1;
    IF @Role=N'Instructor' AND NOT EXISTS
       (SELECT 1 FROM dbo.Users U
        JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
        WHERE U.Username=@Username AND CA.CourseID=@CourseID)
        THROW 53707, 'Instructor may manage attendance only in assigned courses.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.Attendance(StudentID,CourseID,Status,RecordedBy,ClassificationLevel)
        VALUES(@StudentID,@CourseID,@Status,@Username,2);
        SET @NewAttendanceID=CONVERT(INT,SCOPE_IDENTITY());

        INSERT dbo.StudentAttendanceRelease
            (AttendanceID,StudentID,CourseID,Status,DateRecorded,ClassificationLevel)
        SELECT AttendanceID,StudentID,CourseID,Status,DateRecorded,1
        FROM dbo.Attendance WHERE AttendanceID=@NewAttendanceID;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetAttendance @Username NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20),@StudentID INT,@Clearance INT;
    SELECT @Role=[Role],@StudentID=StudentID,@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Role IS NULL THROW 52060,'Unknown user.',1;
    IF @Role=N'Student'
    BEGIN
        IF @Clearance<1 THROW 52061,'Confidential clearance is required.',1;
        SELECT R.AttendanceID,C.CourseName,R.Status,R.DateRecorded
        FROM dbo.StudentAttendanceRelease R JOIN dbo.Course C ON C.CourseID=R.CourseID
        WHERE R.StudentID=@StudentID AND R.ClassificationLevel <= @Clearance;
    END
    ELSE IF @Role=N'TA'
    BEGIN
        IF @Clearance<2 THROW 52062,'MLS No Read Up: Secret clearance is required.',1;
        SELECT A.AttendanceID,A.StudentID,S.FullName,C.CourseName,A.Status,A.DateRecorded
        FROM dbo.Attendance A JOIN dbo.Student S ON S.StudentID=A.StudentID
        JOIN dbo.Course C ON C.CourseID=A.CourseID
        JOIN dbo.CourseAssignments CA ON CA.CourseID=A.CourseID AND CA.TAUsername=@Username;
    END
    ELSE IF @Role IN (N'Admin',N'Instructor')
    BEGIN
        IF @Clearance<2 THROW 52063,'MLS No Read Up: Secret clearance is required.',1;
        SELECT A.AttendanceID,A.StudentID,S.FullName,C.CourseName,A.Status,A.DateRecorded
        FROM dbo.Attendance A JOIN dbo.Student S ON S.StudentID=A.StudentID
        JOIN dbo.Course C ON C.CourseID=A.CourseID
        WHERE @Role=N'Admin' OR EXISTS
          (SELECT 1 FROM dbo.Users U JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
           WHERE U.Username=@Username AND CA.CourseID=A.CourseID);
    END
    ELSE THROW 52064,'Not authorized to view attendance.',1;
END;
GO
