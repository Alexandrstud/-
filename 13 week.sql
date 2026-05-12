/* =========================================================
   WEEK 13
   Security / Access Control / Transactions / Locks
   Проект: Система управления клиникой
   БД: ClinicDB
   ========================================================= */

/* =========================================================
   0. Создание логинов на уровне сервера
   ========================================================= */
USE master;
GO

IF SUSER_ID('clinic_admin_login') IS NULL
BEGIN
    CREATE LOGIN clinic_admin_login
    WITH PASSWORD = 'ClinicAdmin123!';
END
GO

IF SUSER_ID('clinic_staff_login') IS NULL
BEGIN
    CREATE LOGIN clinic_staff_login
    WITH PASSWORD = 'ClinicStaff123!';
END
GO

/* =========================================================
   1. Создание пользователей и ролей в БД
   ========================================================= */
USE ClinicDB;
GO

IF DATABASE_PRINCIPAL_ID('clinic_admin_user') IS NULL
BEGIN
    CREATE USER clinic_admin_user FOR LOGIN clinic_admin_login;
END
GO

IF DATABASE_PRINCIPAL_ID('clinic_staff_user') IS NULL
BEGIN
    CREATE USER clinic_staff_user FOR LOGIN clinic_staff_login;
END
GO

IF NOT EXISTS (
    SELECT 1
    FROM sys.database_principals
    WHERE name = 'clinic_admin_role'
      AND type = 'R'
)
BEGIN
    CREATE ROLE clinic_admin_role;
END
GO

IF NOT EXISTS (
    SELECT 1
    FROM sys.database_principals
    WHERE name = 'clinic_staff_role'
      AND type = 'R'
)
BEGIN
    CREATE ROLE clinic_staff_role;
END
GO

/* Добавление пользователей в роли */
BEGIN TRY
    ALTER ROLE clinic_admin_role ADD MEMBER clinic_admin_user;
END TRY
BEGIN CATCH
END CATCH
GO

BEGIN TRY
    ALTER ROLE clinic_staff_role ADD MEMBER clinic_staff_user;
END TRY
BEGIN CATCH
END CATCH
GO

/* Если в проекте уже есть старый пользователь clinic_user,
   можно тоже включить его в staff role */
IF DATABASE_PRINCIPAL_ID('clinic_user') IS NOT NULL
BEGIN
    BEGIN TRY
        ALTER ROLE clinic_staff_role ADD MEMBER clinic_user;
    END TRY
    BEGIN CATCH
    END CATCH
END
GO

/* =========================================================
   2. Права доступа
   ========================================================= */

/* ---------- ADMIN ROLE ---------- */
/* Полный доступ к объектам схемы dbo */
GRANT SELECT, INSERT, UPDATE, DELETE ON SCHEMA::dbo TO clinic_admin_role;
GRANT EXECUTE ON SCHEMA::dbo TO clinic_admin_role;
GO

/* ---------- STAFF ROLE ---------- */
/* Базовое чтение */
GRANT SELECT ON dbo.Patients TO clinic_staff_role;
GRANT SELECT ON dbo.Doctors TO clinic_staff_role;
GRANT SELECT ON dbo.Departments TO clinic_staff_role;
GRANT SELECT ON dbo.Appointments TO clinic_staff_role;
GRANT SELECT ON dbo.Visits TO clinic_staff_role;
GRANT SELECT ON dbo.Diagnoses TO clinic_staff_role;
GRANT SELECT ON dbo.LabTests TO clinic_staff_role;
GRANT SELECT ON dbo.Payments TO clinic_staff_role;
GO

/* Разрешение работать с записями и оплатами */
GRANT INSERT, UPDATE ON dbo.Appointments TO clinic_staff_role;
GRANT INSERT, UPDATE ON dbo.Payments TO clinic_staff_role;
GO

/* Доступ к views */
IF OBJECT_ID('dbo.vw_PatientContacts', 'V') IS NOT NULL
    GRANT SELECT ON dbo.vw_PatientContacts TO clinic_staff_role;
GO

IF OBJECT_ID('dbo.vw_AppointmentDetails', 'V') IS NOT NULL
    GRANT SELECT ON dbo.vw_AppointmentDetails TO clinic_staff_role;
GO

/* Доступ к procedures */
IF OBJECT_ID('dbo.sp_AddAppointment', 'P') IS NOT NULL
    GRANT EXECUTE ON dbo.sp_AddAppointment TO clinic_staff_role;
GO

/* REVOKE как пример ограничения доступа */
REVOKE DELETE ON dbo.Appointments TO clinic_staff_role;
REVOKE DELETE ON dbo.Payments TO clinic_staff_role;
REVOKE DELETE ON dbo.Patients TO clinic_staff_role;
REVOKE DELETE ON dbo.Doctors TO clinic_staff_role;
GO

/* =========================================================
   3. Транзакционная процедура с блокировками
   Цель: безопасное создание записи на приём
   ========================================================= */

IF OBJECT_ID('dbo.sp_AddAppointmentTxn', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_AddAppointmentTxn;
GO

CREATE PROCEDURE dbo.sp_AddAppointmentTxn
    @PatientID INT,
    @DoctorID INT,
    @AppointmentDate DATE,
    @AppointmentTime TIME,
    @Status NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRAN;

        /* Проверка пациента */
        IF NOT EXISTS (
            SELECT 1
            FROM dbo.Patients
            WHERE PatientID = @PatientID
        )
        BEGIN
            RAISERROR(N'Пациент не найден.', 16, 1);
            ROLLBACK TRAN;
            RETURN;
        END

        /* Проверка врача */
        IF NOT EXISTS (
            SELECT 1
            FROM dbo.Doctors
            WHERE DoctorID = @DoctorID
        )
        BEGIN
            RAISERROR(N'Врач не найден.', 16, 1);
            ROLLBACK TRAN;
            RETURN;
        END

        /* 
           Блокировка подходящих строк:
           UPDLOCK + HOLDLOCK предотвращают параллельную запись
           в тот же слот тем же врачом
        */
        IF EXISTS (
            SELECT 1
            FROM dbo.Appointments WITH (UPDLOCK, HOLDLOCK)
            WHERE DoctorID = @DoctorID
              AND AppointmentDate = @AppointmentDate
              AND AppointmentTime = @AppointmentTime
              AND Status <> N'Отменен'
        )
        BEGIN
            RAISERROR(N'У врача уже есть запись на это время.', 16, 1);
            ROLLBACK TRAN;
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

        DECLARE @NewAppointmentID INT;
        SET @NewAppointmentID = SCOPE_IDENTITY();

        COMMIT TRAN;

        SELECT @NewAppointmentID AS NewAppointmentID;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRAN;

        DECLARE @ErrorMessage NVARCHAR(4000);
        SET @ErrorMessage = ERROR_MESSAGE();

        RAISERROR(@ErrorMessage, 16, 1);
    END CATCH
END;
GO

/* =========================================================
   4. Ещё одна транзакционная процедура:
   безопасное добавление оплаты
   ========================================================= */

IF OBJECT_ID('dbo.sp_AddPaymentTxn', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_AddPaymentTxn;
GO

CREATE PROCEDURE dbo.sp_AddPaymentTxn
    @VisitID INT,
    @Amount DECIMAL(10,2),
    @PaymentDate DATE,
    @PaymentMethod NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRAN;

        /* Проверка посещения */
        IF NOT EXISTS (
            SELECT 1
            FROM dbo.Visits
            WHERE VisitID = @VisitID
        )
        BEGIN
            RAISERROR(N'Посещение не найдено.', 16, 1);
            ROLLBACK TRAN;
            RETURN;
        END

        /* Блокировка строки посещения для конкурентного доступа */
        SELECT VisitID
        FROM dbo.Visits WITH (UPDLOCK, HOLDLOCK)
        WHERE VisitID = @VisitID;

        INSERT INTO dbo.Payments (
            VisitID,
            Amount,
            PaymentDate,
            PaymentMethod
        )
        VALUES (
            @VisitID,
            @Amount,
            @PaymentDate,
            @PaymentMethod
        );

        COMMIT TRAN;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRAN;

        DECLARE @ErrorMessage NVARCHAR(4000);
        SET @ErrorMessage = ERROR_MESSAGE();

        RAISERROR(@ErrorMessage, 16, 1);
    END CATCH
END;
GO

/* =========================================================
   5. Проверка прав доступа
   ========================================================= */

SELECT
    dp.name AS PrincipalName,
    dp.type_desc AS PrincipalType
FROM sys.database_principals dp
WHERE dp.name IN (
    'clinic_admin_user',
    'clinic_staff_user',
    'clinic_admin_role',
    'clinic_staff_role',
    'clinic_user'
)
ORDER BY dp.name;
GO

SELECT
    r.name AS RoleName,
    m.name AS MemberName
FROM sys.database_role_members drm
JOIN sys.database_principals r
    ON drm.role_principal_id = r.principal_id
JOIN sys.database_principals m
    ON drm.member_principal_id = m.principal_id
WHERE r.name IN ('clinic_admin_role', 'clinic_staff_role')
ORDER BY r.name, m.name;
GO

/* =========================================================
   6. Проверка транзакционной процедуры записи
   Раскомментируй для теста
   ========================================================= */

/*
EXEC dbo.sp_AddAppointmentTxn
    @PatientID = 1,
    @DoctorID = 1,
    @AppointmentDate = '2026-05-01',
    @AppointmentTime = '11:30',
    @Status = N'Запланирован';
GO
*/

/* =========================================================
   7. Проверка транзакционной процедуры оплаты
   Раскомментируй для теста
   ========================================================= */

/*
EXEC dbo.sp_AddPaymentTxn
    @VisitID = 1,
    @Amount = 15000,
    @PaymentDate = '2026-05-01',
    @PaymentMethod = N'Карта';
GO
*/

/* =========================================================
   8. Демонстрация конфликта блокировок (ручной тест)
   ========================================================= */

/*
СЦЕНАРИЙ ТЕСТА:

Окно 1:
BEGIN TRAN;
SELECT *
FROM dbo.Appointments WITH (UPDLOCK, HOLDLOCK)
WHERE DoctorID = 1
  AND AppointmentDate = '2026-05-02'
  AND AppointmentTime = '10:00';

WAITFOR DELAY '00:00:20';
ROLLBACK TRAN;
GO

Окно 2 (запустить пока окно 1 ждёт):
EXEC dbo.sp_AddAppointmentTxn
    @PatientID = 2,
    @DoctorID = 1,
    @AppointmentDate = '2026-05-02',
    @AppointmentTime = '10:00',
    @Status = N'Запланирован';
GO

Результат:
второй запрос будет ждать освобождения блокировки,
что демонстрирует работу locks и concurrency control.
*/

/* =========================================================
   9. Просмотр текущих прав (доп. проверка)
   ========================================================= */

SELECT
    dp.state_desc,
    dp.permission_name,
    OBJECT_NAME(dp.major_id) AS ObjectName,
    pr.name AS PrincipalName
FROM sys.database_permissions dp
JOIN sys.database_principals pr
    ON dp.grantee_principal_id = pr.principal_id
WHERE pr.name IN ('clinic_admin_role', 'clinic_staff_role')
ORDER BY pr.name, dp.permission_name;
GO