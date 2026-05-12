-- Показать записи на приём с пациентом и врачом.
SELECT
    a.AppointmentID,
    p.FullName AS PatientName,
    d.FullName AS DoctorName,
    a.AppointmentDate,
    a.AppointmentTime,
    a.Status
FROM Appointments a
INNER JOIN Patients p ON a.PatientID = p.PatientID
INNER JOIN Doctors d ON a.DoctorID = d.DoctorID
ORDER BY a.AppointmentDate DESC, a.AppointmentTime DESC;

-- Показать всех врачей и количество их записей, включая врачей без записей.
SELECT
    d.DoctorID,
    d.FullName AS DoctorName,
    COUNT(a.AppointmentID) AS AppointmentsCount
FROM Doctors d
LEFT JOIN Appointments a ON d.DoctorID = a.DoctorID
GROUP BY d.DoctorID, d.FullName
ORDER BY d.FullName;

-- Показать все записи и пациентов, даже если вдруг для части записей пациент не найден.
SELECT
    p.PatientID,
    p.FullName AS PatientName,
    a.AppointmentID,
    a.AppointmentDate,
    a.Status
FROM Patients p
RIGHT JOIN Appointments a ON p.PatientID = a.PatientID
ORDER BY a.AppointmentDate DESC;

-- Показать соответствие пациентов и записей, включая несвязанные строки с обеих сторон.
SELECT
    p.PatientID,
    p.FullName AS PatientName,
    a.AppointmentID,
    a.AppointmentDate,
    a.Status
FROM Patients p
FULL JOIN Appointments a ON p.PatientID = a.PatientID
ORDER BY p.FullName, a.AppointmentDate;

-- Показать все возможные комбинации пациентов и врачей.
SELECT
    p.FullName AS PatientName,
    d.FullName AS DoctorName
FROM Patients p
CROSS JOIN Doctors d
ORDER BY p.FullName, d.FullName;