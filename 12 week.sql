USE ClinicDB;
GO
/* =========================================================
   1. Таблицы аудита
   ========================================================= */

CREATE TABLE dbo.AppointmentAudit (
    AuditID INT IDENTITY(1,1) PRIMARY KEY,
    AppointmentID INT NULL,
    ActionType NVARCHAR(20) NOT NULL,
    ActionDate DATETIME NOT NULL DEFAULT GETDATE(),
    PerformedBy NVARCHAR(128) NOT NULL DEFAULT SUSER_SNAME()
);
GO

CREATE TABLE dbo.DDLAudit (
    AuditID INT IDENTITY(1,1) PRIMARY KEY,
    EventType NVARCHAR(100) NOT NULL,
    ObjectName NVARCHAR(256) NULL,
    SchemaName NVARCHAR(256) NULL,
    CommandText NVARCHAR(MAX) NULL,
    LoginName NVARCHAR(256) NULL,
    EventDate DATETIME NOT NULL DEFAULT GETDATE()
);
GO

/* =========================================================
   2. VIEW
   ========================================================= */

/* 2.1 Updatable view */
CREATE VIEW dbo.vw_PatientContacts
AS
SELECT
    PatientID,
    FullName,
    Phone,
    Address
FROM dbo.Patients;
GO

/* 2.2 Non-updatable view */
CREATE VIEW dbo.vw_AppointmentDetails
AS
SELECT
    a.AppointmentID,
    p.FullName AS PatientName,
    d.FullName AS DoctorName,
    d.Specialization,
    dep.DepartmentName,
    a.AppointmentDate,
    a.AppointmentTime,
    a.Status
FROM dbo.Appointments a
JOIN dbo.Patients p ON a.PatientID = p.PatientID
JOIN dbo.Doctors d ON a.DoctorID = d.DoctorID
JOIN dbo.Departments dep ON d.DepartmentID = dep.DepartmentID;
GO

/* =========================================================
   3. Stored Procedure
   ========================================================= */

CREATE PROCEDURE dbo.sp_AddAppointment
    @PatientID INT,
    @DoctorID INT,
    @AppointmentDate DATE,
    @AppointmentTime TIME,
    @Status NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (
        SELECT 1
        FROM dbo.Patients
        WHERE PatientID = @PatientID
    )
    BEGIN
        RAISERROR(N'Пациент не найден.', 16, 1);
        RETURN;
    END

    IF NOT EXISTS (
        SELECT 1
        FROM dbo.Doctors
        WHERE DoctorID = @DoctorID
    )
    BEGIN
        RAISERROR(N'Врач не найден.', 16, 1);
        RETURN;
    END

    IF EXISTS (
        SELECT 1
        FROM dbo.Appointments
        WHERE DoctorID = @DoctorID
          AND AppointmentDate = @AppointmentDate
          AND AppointmentTime = @AppointmentTime
          AND Status <> N'Отменен'
    )
    BEGIN
        RAISERROR(N'У врача уже есть запись на это время.', 16, 1);
        RETURN;
    END

    INSERT INTO dbo.Appointments (
        PatientID,
        DoctorID,
        AppointmentDate,
        AppointmentTime,
        Status
    )
    VALUES (
        @PatientID,
        @DoctorID,
        @AppointmentDate,
        @AppointmentTime,
        @Status
    );

    SELECT SCOPE_IDENTITY() AS NewAppointmentID;
END;
GO

/* =========================================================
   4. DML Trigger
   ========================================================= */

CREATE TRIGGER dbo.trg_AppointmentAudit
ON dbo.Appointments
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    /* INSERT */
    INSERT INTO dbo.AppointmentAudit (AppointmentID, ActionType)
    SELECT i.AppointmentID, N'INSERT'
    FROM inserted i
    LEFT JOIN deleted d ON i.AppointmentID = d.AppointmentID
    WHERE d.AppointmentID IS NULL;

    /* UPDATE */
    INSERT INTO dbo.AppointmentAudit (AppointmentID, ActionType)
    SELECT i.AppointmentID, N'UPDATE'
    FROM inserted i
    INNER JOIN deleted d ON i.AppointmentID = d.AppointmentID;

    /* DELETE */
    INSERT INTO dbo.AppointmentAudit (AppointmentID, ActionType)
    SELECT d.AppointmentID, N'DELETE'
    FROM deleted d
    LEFT JOIN inserted i ON d.AppointmentID = i.AppointmentID
    WHERE i.AppointmentID IS NULL;
END;
GO

/* =========================================================
   5. DDL Trigger
   ========================================================= */

CREATE TRIGGER trg_DDLAudit
ON DATABASE
FOR
    CREATE_TABLE, ALTER_TABLE, DROP_TABLE,
    CREATE_VIEW, ALTER_VIEW, DROP_VIEW,
    CREATE_PROCEDURE, ALTER_PROCEDURE, DROP_PROCEDURE
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @EventData XML;
    SET @EventData = EVENTDATA();

    INSERT INTO dbo.DDLAudit (
        EventType,
        ObjectName,
        SchemaName,
        CommandText,
        LoginName
    )
    VALUES (
        @EventData.value('(/EVENT_INSTANCE/EventType)[1]', 'NVARCHAR(100)'),
        @EventData.value('(/EVENT_INSTANCE/ObjectName)[1]', 'NVARCHAR(256)'),
        @EventData.value('(/EVENT_INSTANCE/SchemaName)[1]', 'NVARCHAR(256)'),
        @EventData.value('(/EVENT_INSTANCE/TSQLCommand/CommandText)[1]', 'NVARCHAR(4000)'),
        @EventData.value('(/EVENT_INSTANCE/LoginName)[1]', 'NVARCHAR(256)')
    );
END;
GO

/* =========================================================
   6. Проверка VIEW
   ========================================================= */

SELECT * FROM dbo.vw_PatientContacts;
GO

SELECT * FROM dbo.vw_AppointmentDetails;
GO

/* =========================================================
   7. Проверка Stored Procedure
   Раскомментируй при необходимости
   ========================================================= */

EXEC dbo.sp_AddAppointment
    @PatientID = 1,
    @DoctorID = 1,
    @AppointmentDate = '2026-04-25',
    @AppointmentTime = '11:00',
    @Status = N'Запланирован';
GO


/* =========================================================
   8. Проверка DML Trigger
   ========================================================= */

SELECT * FROM dbo.AppointmentAudit ORDER BY AuditID DESC;
GO

/* =========================================================
   9. Проверка DDL Trigger
   Раскомментируй при необходимости
   ========================================================= */


CREATE TABLE dbo.TestDDL (
    ID INT PRIMARY KEY
);
GO

DROP TABLE dbo.TestDDL;
GO


SELECT * FROM dbo.DDLAudit ORDER BY AuditID DESC;
GO