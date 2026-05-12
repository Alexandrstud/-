USE ClinicDB;
GO

/* =========================================================
   WEEK 14
   Оптимизация запросов / Non-Clustered & Clustered Index /
   Методы шифрования данных
   Проект: Система управления клиникой
   БД: ClinicDB
   ========================================================= */

/* =========================================================
   0. Удаление старых индексов, если они уже существуют
   ========================================================= */

IF EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE name = 'IX_Appointments_Doctor_Date_Time'
      AND object_id = OBJECT_ID('dbo.Appointments')
)
    DROP INDEX IX_Appointments_Doctor_Date_Time ON dbo.Appointments;
GO

IF EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE name = 'IX_Appointments_Patient_Date'
      AND object_id = OBJECT_ID('dbo.Appointments')
)
    DROP INDEX IX_Appointments_Patient_Date ON dbo.Appointments;
GO

IF EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE name = 'IX_Visits_AppointmentID'
      AND object_id = OBJECT_ID('dbo.Visits')
)
    DROP INDEX IX_Visits_AppointmentID ON dbo.Visits;
GO

IF EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE name = 'IX_Payments_PaymentDate'
      AND object_id = OBJECT_ID('dbo.Payments')
)
    DROP INDEX IX_Payments_PaymentDate ON dbo.Payments;
GO

IF EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE name = 'IX_Payments_VisitID'
      AND object_id = OBJECT_ID('dbo.Payments')
)
    DROP INDEX IX_Payments_VisitID ON dbo.Payments;
GO

IF EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE name = 'IX_Doctors_DepartmentID'
      AND object_id = OBJECT_ID('dbo.Doctors')
)
    DROP INDEX IX_Doctors_DepartmentID ON dbo.Doctors;
GO

IF EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE name = 'IX_LabTests_VisitID_TestDate'
      AND object_id = OBJECT_ID('dbo.LabTests')
)
    DROP INDEX IX_LabTests_VisitID_TestDate ON dbo.LabTests;
GO

/* =========================================================
   1. Создание NON-CLUSTERED INDEX
   ========================================================= */

/* Оптимизация поиска занятости врача и расписания */
CREATE NONCLUSTERED INDEX IX_Appointments_Doctor_Date_Time
ON dbo.Appointments (DoctorID, AppointmentDate, AppointmentTime)
INCLUDE (PatientID, Status);
GO

/* Оптимизация истории записей пациента */
CREATE NONCLUSTERED INDEX IX_Appointments_Patient_Date
ON dbo.Appointments (PatientID, AppointmentDate)
INCLUDE (DoctorID, AppointmentTime, Status);
GO

/* Оптимизация связи Visits -> Appointments */
CREATE NONCLUSTERED INDEX IX_Visits_AppointmentID
ON dbo.Visits (AppointmentID)
INCLUDE (VisitDate, Complaints, Notes);
GO

/* Оптимизация выборок оплат по дате */
CREATE NONCLUSTERED INDEX IX_Payments_PaymentDate
ON dbo.Payments (PaymentDate)
INCLUDE (VisitID, Amount, PaymentMethod);
GO

/* Оптимизация связи Payments -> Visits */
CREATE NONCLUSTERED INDEX IX_Payments_VisitID
ON dbo.Payments (VisitID)
INCLUDE (Amount, PaymentDate, PaymentMethod);
GO

/* Оптимизация связи Doctors -> Departments */
CREATE NONCLUSTERED INDEX IX_Doctors_DepartmentID
ON dbo.Doctors (DepartmentID)
INCLUDE (FullName, Specialization, Phone);
GO

/* Оптимизация выборок анализов */
CREATE NONCLUSTERED INDEX IX_LabTests_VisitID_TestDate
ON dbo.LabTests (VisitID, TestDate)
INCLUDE (TestName, Result);
GO

/* =========================================================
   2. Пример CLUSTERED INDEX на отчетной таблице
   ========================================================= */

/* Для демонстрации clustered index создаём агрегированную таблицу */
IF OBJECT_ID('dbo.MonthlyPaymentSummary', 'U') IS NOT NULL
    DROP TABLE dbo.MonthlyPaymentSummary;
GO

CREATE TABLE dbo.MonthlyPaymentSummary (
    SummaryID INT IDENTITY(1,1) NOT NULL,
    SummaryMonth DATE NOT NULL,
    PaymentsCount INT NOT NULL,
    TotalAmount DECIMAL(18,2) NOT NULL,
    CONSTRAINT PK_MonthlyPaymentSummary PRIMARY KEY NONCLUSTERED (SummaryID)
);
GO

CREATE UNIQUE CLUSTERED INDEX CIX_MonthlyPaymentSummary_SummaryMonth
ON dbo.MonthlyPaymentSummary (SummaryMonth);
GO

INSERT INTO dbo.MonthlyPaymentSummary (SummaryMonth, PaymentsCount, TotalAmount)
SELECT
    CAST(DATEADD(MONTH, DATEDIFF(MONTH, 0, PaymentDate), 0) AS DATE) AS SummaryMonth,
    COUNT(*) AS PaymentsCount,
    SUM(Amount) AS TotalAmount
FROM dbo.Payments
GROUP BY DATEADD(MONTH, DATEDIFF(MONTH, 0, PaymentDate), 0);
GO

/* =========================================================
   3. Методы шифрования данных
   Используем:
   - Database Master Key
   - Certificate
   - Symmetric Key
   ========================================================= */

IF NOT EXISTS (
    SELECT 1
    FROM sys.symmetric_keys
    WHERE name = '##MS_DatabaseMasterKey##'
)
BEGIN
    CREATE MASTER KEY ENCRYPTION BY PASSWORD = 'ClinicMasterKey_2026!';
END
GO

IF NOT EXISTS (
    SELECT 1
    FROM sys.certificates
    WHERE name = 'ClinicDataCertificate'
)
BEGIN
    CREATE CERTIFICATE ClinicDataCertificate
    WITH SUBJECT = 'Certificate for encrypting sensitive clinic data';
END
GO

IF NOT EXISTS (
    SELECT 1
    FROM sys.symmetric_keys
    WHERE name = 'ClinicSymmetricKey'
)
BEGIN
    CREATE SYMMETRIC KEY ClinicSymmetricKey
    WITH ALGORITHM = AES_256
    ENCRYPTION BY CERTIFICATE ClinicDataCertificate;
END
GO

/* Таблица для хранения зашифрованных чувствительных данных пациентов */
IF OBJECT_ID('dbo.PatientSensitiveEncrypted', 'U') IS NOT NULL
    DROP TABLE dbo.PatientSensitiveEncrypted;
GO

CREATE TABLE dbo.PatientSensitiveEncrypted (
    PatientID INT PRIMARY KEY,
    PhoneEncrypted VARBINARY(MAX) NULL,
    AddressEncrypted VARBINARY(MAX) NULL,
    RefreshedAt DATETIME NOT NULL DEFAULT GETDATE()
);
GO

/* Процедура обновления шифрованных данных */
IF OBJECT_ID('dbo.sp_RefreshPatientSensitiveData', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_RefreshPatientSensitiveData;
GO

CREATE PROCEDURE dbo.sp_RefreshPatientSensitiveData
AS
BEGIN
    SET NOCOUNT ON;

    OPEN SYMMETRIC KEY ClinicSymmetricKey
    DECRYPTION BY CERTIFICATE ClinicDataCertificate;

    DELETE FROM dbo.PatientSensitiveEncrypted;

    INSERT INTO dbo.PatientSensitiveEncrypted (
        PatientID,
        PhoneEncrypted,
        AddressEncrypted,
        RefreshedAt
    )
    SELECT
        PatientID,
        EncryptByKey(Key_GUID('ClinicSymmetricKey'), CONVERT(NVARCHAR(200), Phone)),
        EncryptByKey(Key_GUID('ClinicSymmetricKey'), CONVERT(NVARCHAR(400), Address)),
        GETDATE()
    FROM dbo.Patients;

    CLOSE SYMMETRIC KEY ClinicSymmetricKey;
END;
GO

/* Заполняем таблицу шифрованных данных */
EXEC dbo.sp_RefreshPatientSensitiveData;
GO

/* =========================================================
   4. Пример чтения зашифрованных данных
   ========================================================= */

OPEN SYMMETRIC KEY ClinicSymmetricKey
DECRYPTION BY CERTIFICATE ClinicDataCertificate;
GO

SELECT
    pse.PatientID,
    CONVERT(NVARCHAR(200), DecryptByKey(pse.PhoneEncrypted)) AS DecryptedPhone,
    CONVERT(NVARCHAR(400), DecryptByKey(pse.AddressEncrypted)) AS DecryptedAddress,
    pse.RefreshedAt
FROM dbo.PatientSensitiveEncrypted pse
ORDER BY pse.PatientID;
GO

CLOSE SYMMETRIC KEY ClinicSymmetricKey;
GO

/* =========================================================
   5. Оптимизированные запросы (5 штук)
   ========================================================= */

/* ---------------------------------------------------------
   Query 1
   Расписание конкретного врача по периоду
   Использует IX_Appointments_Doctor_Date_Time
   --------------------------------------------------------- */
SELECT
    a.AppointmentID,
    a.AppointmentDate,
    a.AppointmentTime,
    a.Status,
    p.FullName AS PatientName
FROM dbo.Appointments a
JOIN dbo.Patients p ON a.PatientID = p.PatientID
WHERE a.DoctorID = 1
  AND a.AppointmentDate BETWEEN '2025-01-01' AND '2026-12-31'
ORDER BY a.AppointmentDate, a.AppointmentTime;
GO

/* ---------------------------------------------------------
   Query 2
   История записей конкретного пациента
   Использует IX_Appointments_Patient_Date
   --------------------------------------------------------- */
SELECT
    a.AppointmentID,
    a.AppointmentDate,
    a.AppointmentTime,
    a.Status,
    d.FullName AS DoctorName,
    d.Specialization
FROM dbo.Appointments a
JOIN dbo.Doctors d ON a.DoctorID = d.DoctorID
WHERE a.PatientID = 1
ORDER BY a.AppointmentDate DESC, a.AppointmentTime DESC;
GO

/* ---------------------------------------------------------
   Query 3
   Оплаты за период
   Использует IX_Payments_PaymentDate
   --------------------------------------------------------- */
SELECT
    pay.PaymentID,
    pay.PaymentDate,
    pay.Amount,
    pay.PaymentMethod,
    p.FullName AS PatientName,
    d.FullName AS DoctorName
FROM dbo.Payments pay
JOIN dbo.Visits v ON pay.VisitID = v.VisitID
JOIN dbo.Appointments a ON v.AppointmentID = a.AppointmentID
JOIN dbo.Patients p ON a.PatientID = p.PatientID
JOIN dbo.Doctors d ON a.DoctorID = d.DoctorID
WHERE pay.PaymentDate BETWEEN '2025-01-01' AND '2026-12-31'
ORDER BY pay.PaymentDate DESC, pay.PaymentID DESC;
GO

/* ---------------------------------------------------------
   Query 4
   Ежемесячная финансовая сводка
   Использует clustered index на MonthlyPaymentSummary
   --------------------------------------------------------- */
SELECT
    SummaryMonth,
    PaymentsCount,
    TotalAmount
FROM dbo.MonthlyPaymentSummary
ORDER BY SummaryMonth DESC;
GO

/* ---------------------------------------------------------
   Query 5
   Анализы пациента с датой посещения
   Использует IX_LabTests_VisitID_TestDate и IX_Visits_AppointmentID
   --------------------------------------------------------- */
SELECT
    lt.TestID,
    lt.TestName,
    lt.Result,
    lt.TestDate,
    v.VisitDate,
    p.FullName AS PatientName
FROM dbo.LabTests lt
JOIN dbo.Visits v ON lt.VisitID = v.VisitID
JOIN dbo.Appointments a ON v.AppointmentID = a.AppointmentID
JOIN dbo.Patients p ON a.PatientID = p.PatientID
WHERE a.PatientID = 1
ORDER BY lt.TestDate DESC, lt.TestID DESC;
GO

/* =========================================================
   6. Проверка созданных индексов
   ========================================================= */

SELECT
    t.name AS TableName,
    i.name AS IndexName,
    i.type_desc AS IndexType,
    i.is_primary_key,
    i.is_unique
FROM sys.indexes i
JOIN sys.tables t ON i.object_id = t.object_id
WHERE t.name IN (
    'Appointments',
    'Visits',
    'Payments',
    'Doctors',
    'LabTests',
    'MonthlyPaymentSummary'
)
  AND i.name IS NOT NULL
ORDER BY t.name, i.name;
GO

/* =========================================================
   7. Дополнительно: статистика IO/TIME
   Можно раскомментировать для демонстрации оптимизации
   ========================================================= */

/*
SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT
    a.AppointmentID,
    a.AppointmentDate,
    a.AppointmentTime,
    a.Status
FROM dbo.Appointments a
WHERE a.DoctorID = 1
  AND a.AppointmentDate BETWEEN '2025-01-01' AND '2026-12-31'
ORDER BY a.AppointmentDate, a.AppointmentTime;

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
GO
*/