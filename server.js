const express = require("express");
const sql = require("mssql");
const path = require("path");
const session = require("express-session");

const app = express();
const PORT = 3000;

app.use(express.json());

app.use(session({
  secret: "clinic-secret-key",
  resave: false,
  saveUninitialized: false,
  cookie: {
    maxAge: 1000 * 60 * 60
  }
}));

const dbConfig = {
  user: "clinic_user",
  password: "123456",
  server: "127.0.0.1",
  port: 1433,
  database: "ClinicDB",
  options: {
    encrypt: false,
    trustServerCertificate: true
  }
};

let pool;

const users = [
  { login: "admin", password: "12345", role: "admin", name: "Администратор" },
  { login: "doctor", password: "12345", role: "doctor", name: "Доктор" },
  { login: "accountant", password: "12345", role: "accountant", name: "Бухгалтер" }
];

async function startServer() {
  try {
    pool = await sql.connect(dbConfig);
    console.log("Подключение к SQL Server успешно");

    app.listen(PORT, () => {
      console.log(`Сервер запущен: http://localhost:${PORT}`);
    });
  } catch (error) {
    console.error("Ошибка подключения к БД:", error.message);
  }
}

app.post("/api/login", (req, res) => {
  const { login, password } = req.body;

  const user = users.find(
    u => u.login === login && u.password === password
  );

  if (!user) {
    return res.status(401).json({
      error: "Неверный логин или пароль"
    });
  }

  req.session.user = {
    login: user.login,
    role: user.role,
    name: user.name
  };

  res.json({
    success: true,
    user: req.session.user
  });
});

app.get("/api/me", (req, res) => {
  if (!req.session.user) {
    return res.status(401).json({ error: "Не авторизован" });
  }

  res.json(req.session.user);
});

app.post("/api/logout", (req, res) => {
  req.session.destroy(() => {
    res.json({ success: true });
  });
});


function requireAuthPage(req, res, next) {
  if (
    req.path === "/login.html" ||
    req.path.startsWith("/css/") ||
    req.path.startsWith("/js/") ||
    req.path.startsWith("/images/") ||
    req.path.startsWith("/api/login") ||
    req.path.startsWith("/api/me") ||
    req.path.startsWith("/api/logout")
  ) {
    return next();
  }

  if (req.path.endsWith(".html") || req.path === "/") {
    if (!req.session.user) {
      return res.redirect("/login.html");
    }
  }

  next();
}

function requirePageAccess(req, res, next) {
  if (
    req.path === "/login.html" ||
    req.path.startsWith("/css/") ||
    req.path.startsWith("/js/") ||
    req.path.startsWith("/images/") ||
    req.path.startsWith("/api/")
  ) {
    return next();
  }

  const user = req.session.user;

  if (!user) return next();

  const role = user.role;
  const page = req.path;

  if (role === "admin") {
    return next();
  }

  if (role === "doctor") {
    const allowed = [
      "/",
      "/index.html",
      "/patients.html",
      "/doctors.html",
      "/appointments.html",
      "/help.html"
    ];

    if (!allowed.includes(page)) {
      return res.redirect("/index.html");
    }
  }

  if (role === "accountant") {
    const allowed = [
      "/",
      "/index.html",
      "/billing.html",
      "/help.html"
    ];

    if (!allowed.includes(page)) {
      return res.redirect("/billing.html");
    }
  }

  next();
}

function requireRole(...allowedRoles) {
  return (req, res, next) => {
    if (!req.session.user) {
      return res.status(401).json({ error: "Не авторизован" });
    }

    if (!allowedRoles.includes(req.session.user.role)) {
      return res.status(403).json({ error: "Недостаточно прав" });
    }

    next();
  };
}

app.use(requireAuthPage);
app.use(requirePageAccess);

app.use(express.static(path.join(__dirname, "public")));

// GET /api/patients
// Возвращает список пациентов для левой колонки
app.get("/api/patients", requireRole("admin", "doctor"), async (req, res) => {
  try {
    const result = await pool.request().query(`
      select
          PatientID,
          FullName,
          BirthDate,
          Gender,
          Phone,
          Address
      from Patients
      order by FullName;
    `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/patients:", error.message);
    res.status(500).json({ error: "Не удалось получить список пациентов" });
  }
});

// GET /api/patients/:id
// Возвращает полную карточку одного пациента
app.get("/api/patients/:id", requireRole("admin", "doctor"), async (req, res) => {
  try {
    const patientId = parseInt(req.params.id, 10);

    if (isNaN(patientId)) {
      return res.status(400).json({ error: "Некорректный ID пациента" });
    }

    const result = await pool
      .request()
      .input("PatientID", sql.Int, patientId)
      .query(`
        select
            PatientID,
            FullName,
            BirthDate,
            Gender,
            Phone,
            Address
        from Patients
        where PatientID = @PatientID;
      `);

    if (result.recordset.length === 0) {
      return res.status(404).json({ error: "Пациент не найден" });
    }

    res.json(result.recordset[0]);
  } catch (error) {
    console.error("Ошибка в /api/patients/:id:", error.message);
    res.status(500).json({ error: "Не удалось получить данные пациента" });
  }
});
app.delete("/api/patients/:id", requireRole("admin"), async (req, res) => {
  try {
    const id = parseInt(req.params.id);

    const check = await pool.request()
      .input("id", sql.Int, id)
      .query("SELECT TOP 1 AppointmentID FROM Appointments WHERE PatientID = @id");

    if (check.recordset.length > 0) {
      return res.status(409).json({
        error: "Нельзя удалить пациента — есть записи"
      });
    }

    await pool.request()
      .input("id", sql.Int, id)
      .query("DELETE FROM Patients WHERE PatientID = @id");

    res.json({ message: "OK" });

  } catch (e) {
    res.status(500).json({ error: "Ошибка удаления" });
  }
});
// GET /api/patients/:id/visits
// Возвращает список посещений выбранного пациента
app.get("/api/patients/:id/visits", async (req, res) => {
  try {
    const patientId = parseInt(req.params.id, 10);

    if (isNaN(patientId)) {
      return res.status(400).json({ error: "Некорректный ID пациента" });
    }

    const result = await pool
      .request()
      .input("PatientID", sql.Int, patientId)
      .query(`
        select
          v.VisitID,
          v.VisitDate,
          d.FullName as DoctorName,
          d.Specialization,
          a.Status,
          v.Complaints,
          v.Notes
        from Visits v
        inner join Appointments a on v.AppointmentID = a.AppointmentID
        inner join Doctors d on a.DoctorID = d.DoctorID
        where a.PatientID = @PatientID
        order by v.VisitDate desc, v.VisitID desc;
      `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/patients/:id/visits:", error.message);
    res.status(500).json({ error: "Не удалось получить посещения пациента" });
  }
});
// GET /api/patients/:id/diagnoses
// Возвращает список диагнозов выбранного пациента
app.get("/api/patients/:id/diagnoses", async (req, res) => {
  try {
    const patientId = parseInt(req.params.id, 10);

    if (isNaN(patientId)) {
      return res.status(400).json({ error: "Некорректный ID пациента" });
    }

    const result = await pool
      .request()
      .input("PatientID", sql.Int, patientId)
      .query(`
        select
          d.DiagnosisID,
          d.DiagnosisName,
          d.Treatment,
          v.VisitID,
          v.VisitDate,
          doc.FullName as DoctorName,
          doc.Specialization
        from Diagnoses d
        inner join Visits v on d.VisitID = v.VisitID
        inner join Appointments a on v.AppointmentID = a.AppointmentID
        inner join Doctors doc on a.DoctorID = doc.DoctorID
        where a.PatientID = @PatientID
        order by v.VisitDate desc, d.DiagnosisID desc;
      `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/patients/:id/diagnoses:", error.message);
    res.status(500).json({ error: "Не удалось получить диагнозы пациента" });
  }
});
// GET /api/patients/:id/lab-tests
// Возвращает список анализов выбранного пациента
app.get("/api/patients/:id/lab-tests", async (req, res) => {
  try {
    const patientId = parseInt(req.params.id, 10);

    if (isNaN(patientId)) {
      return res.status(400).json({ error: "Некорректный ID пациента" });
    }

    const result = await pool
      .request()
      .input("PatientID", sql.Int, patientId)
      .query(`
        select
          lt.TestID,
          lt.TestName,
          lt.Result,
          lt.TestDate,
          v.VisitID,
          doc.FullName as DoctorName,
          doc.Specialization
        from LabTests lt
        inner join Visits v on lt.VisitID = v.VisitID
        inner join Appointments a on v.AppointmentID = a.AppointmentID
        inner join Doctors doc on a.DoctorID = doc.DoctorID
        where a.PatientID = @PatientID
        order by lt.TestDate desc, lt.TestID desc;
      `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/patients/:id/lab-tests:", error.message);
    res.status(500).json({ error: "Не удалось получить анализы пациента" });
  }
});
// GET /api/patients/:id/payments
// Возвращает список оплат выбранного пациента
app.get("/api/patients/:id/payments", async (req, res) => {
  try {
    const patientId = parseInt(req.params.id, 10);

    if (isNaN(patientId)) {
      return res.status(400).json({ error: "Некорректный ID пациента" });
    }

    const result = await pool
      .request()
      .input("PatientID", sql.Int, patientId)
      .query(`
        select
          p.PaymentID,
          p.Amount,
          p.PaymentDate,
          p.PaymentMethod,
          v.VisitID,
          v.VisitDate,
          doc.FullName as DoctorName,
          doc.Specialization
        from Payments p
        inner join Visits v on p.VisitID = v.VisitID
        inner join Appointments a on v.AppointmentID = a.AppointmentID
        inner join Doctors doc on a.DoctorID = doc.DoctorID
        where a.PatientID = @PatientID
        order by p.PaymentDate desc, p.PaymentID desc;
      `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/patients/:id/payments:", error.message);
    res.status(500).json({ error: "Не удалось получить оплаты пациента" });
  }
});
// GET /api/doctors
app.get("/api/doctors", async (req, res) => {
  try {
    const result = await pool.request().query(`
      select
        d.DoctorID,
        d.FullName,
        d.Specialization,
        d.Phone,
        dep.DepartmentName
      from Doctors d
      inner join Departments dep on d.DepartmentID = dep.DepartmentID
      order by d.FullName;
    `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/doctors:", error.message);
    res.status(500).json({ error: "Не удалось получить список врачей" });
  }
});
// GET /api/doctors/:id
app.get("/api/doctors/:id", async (req, res) => {
  try {
    const doctorId = parseInt(req.params.id, 10);

    if (isNaN(doctorId)) {
      return res.status(400).json({ error: "Некорректный ID врача" });
    }

    const result = await pool
      .request()
      .input("DoctorID", sql.Int, doctorId)
      .query(`
        select
          d.DoctorID,
          d.FullName,
          d.Specialization,
          d.Phone,
          dep.DepartmentName
        from Doctors d
        inner join Departments dep on d.DepartmentID = dep.DepartmentID
        where d.DoctorID = @DoctorID;
      `);

    if (result.recordset.length === 0) {
      return res.status(404).json({ error: "Врач не найден" });
    }

    res.json(result.recordset[0]);
  } catch (error) {
    console.error("Ошибка в /api/doctors/:id:", error.message);
    res.status(500).json({ error: "Не удалось получить данные врача" });
  }
});
// GET /api/doctors/:id/appointments
app.get("/api/doctors/:id/appointments", async (req, res) => {
  try {
    const doctorId = parseInt(req.params.id, 10);

    if (isNaN(doctorId)) {
      return res.status(400).json({ error: "Некорректный ID врача" });
    }

    const result = await pool
      .request()
      .input("DoctorID", sql.Int, doctorId)
      .query(`
        select
          a.AppointmentID,
          a.AppointmentDate,
          a.AppointmentTime,
          a.Status,
          p.PatientID,
          p.FullName as PatientName,
          p.Phone as PatientPhone
        from Appointments a
        inner join Patients p on a.PatientID = p.PatientID
        where a.DoctorID = @DoctorID
        order by a.AppointmentDate desc, a.AppointmentTime desc;
      `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/doctors/:id/appointments:", error.message);
    res.status(500).json({ error: "Не удалось получить записи врача" });
  }
});
// GET /api/doctors/:id/patients
app.get("/api/doctors/:id/patients", async (req, res) => {
  try {
    const doctorId = parseInt(req.params.id, 10);

    if (isNaN(doctorId)) {
      return res.status(400).json({ error: "Некорректный ID врача" });
    }

    const result = await pool
      .request()
      .input("DoctorID", sql.Int, doctorId)
      .query(`
        select distinct
          p.PatientID,
          p.FullName,
          p.BirthDate,
          p.Gender,
          p.Phone,
          p.Address
        from Appointments a
        inner join Patients p on a.PatientID = p.PatientID
        where a.DoctorID = @DoctorID
        order by p.FullName;
      `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/doctors/:id/patients:", error.message);
    res.status(500).json({ error: "Не удалось получить пациентов врача" });
  }
});
// GET /api/appointments
app.get("/api/appointments", requireRole("admin", "doctor", "accountant"), async (req, res) => {
  try {
    const result = await pool.request().query(`
      select
        a.AppointmentID,
        a.AppointmentDate,
        a.AppointmentTime,
        a.Status,
        p.PatientID,
        p.FullName as PatientName,
        d.DoctorID,
        d.FullName as DoctorName,
        v.VisitID
      from Appointments a
      inner join Patients p on a.PatientID = p.PatientID
      inner join Doctors d on a.DoctorID = d.DoctorID
      left join Visits v on a.AppointmentID = v.AppointmentID
      order by a.AppointmentDate desc, a.AppointmentTime desc;
    `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/appointments:", error.message);
    res.status(500).json({ error: "Не удалось получить записи на прием" });
  }
});
// POST /api/appointments
app.post("/api/appointments", requireRole("admin", "doctor"), async (req, res) => {
  try {
    const {
      patientId,
      doctorId,
      appointmentDate,
      appointmentTime,
      status
    } = req.body;

    if (!patientId || !doctorId || !appointmentDate || !appointmentTime || !status) {
      return res.status(400).json({ error: "Не заполнены обязательные поля" });
    }

    const normalizedTime = appointmentTime.length === 5
      ? appointmentTime + ":00"
      : appointmentTime;

    const conflictCheck = await pool
      .request()
      .input("DoctorID", sql.Int, doctorId)
      .input("AppointmentDate", sql.Date, appointmentDate)
      .input("AppointmentTime", sql.VarChar(8), normalizedTime)
      .query(`
        select top 1 AppointmentID
        from Appointments
        where DoctorID = @DoctorID
          and AppointmentDate = @AppointmentDate
          and AppointmentTime = cast(@AppointmentTime as time)
          and Status <> N'Отменен';
      `);

    if (conflictCheck.recordset.length > 0) {
      return res.status(409).json({
        error: "Это время у врача уже занято"
      });
    }

    const result = await pool
      .request()
      .input("PatientID", sql.Int, patientId)
      .input("DoctorID", sql.Int, doctorId)
      .input("AppointmentDate", sql.Date, appointmentDate)
      .input("AppointmentTime", sql.VarChar(8), normalizedTime)
      .input("Status", sql.NVarChar(50), status)
      .query(`
        insert into Appointments (PatientID, DoctorID, AppointmentDate, AppointmentTime, Status)
        values (
          @PatientID,
          @DoctorID,
          @AppointmentDate,
          cast(@AppointmentTime as time),
          @Status
        );

        select scope_identity() as AppointmentID;
      `);

    res.status(201).json({
      message: "Запись успешно создана",
      AppointmentID: result.recordset[0].AppointmentID
    });
  } catch (error) {
    console.error("Ошибка в POST /api/appointments:", error);
    res.status(500).json({ error: "Не удалось создать запись" });
  }
});
// POST /api/patients
app.post("/api/patients", requireRole("admin", "doctor"), async (req, res) => {
  try {
    const { fullName, birthDate, gender, phone, address } = req.body;

    const normalizedFullName = String(fullName || "").trim();
    const normalizedPhone = String(phone || "").trim();
    const normalizedAddress = String(address || "").trim();

    if (!normalizedFullName) {
      return res.status(400).json({ error: "ФИО обязательно" });
    }

    if (normalizedFullName.length < 5) {
      return res.status(400).json({ error: "ФИО слишком короткое" });
    }

    if (!birthDate) {
      return res.status(400).json({ error: "Дата рождения обязательна" });
    }

    const today = new Date();
    const birth = new Date(birthDate);

    if (Number.isNaN(birth.getTime())) {
      return res.status(400).json({ error: "Некорректная дата рождения" });
    }

    if (birth > today) {
      return res.status(400).json({ error: "Дата рождения не может быть в будущем" });
    }

    if (normalizedPhone && normalizedPhone.replace(/[^\d+]/g, "").length < 6) {
      return res.status(400).json({ error: "Некорректный номер телефона" });
    }

    const result = await pool
      .request()
      .input("FullName", sql.NVarChar(200), normalizedFullName)
      .input("BirthDate", sql.Date, birthDate)
      .input("Gender", sql.NVarChar(20), gender || null)
      .input("Phone", sql.NVarChar(50), normalizedPhone || null)
      .input("Address", sql.NVarChar(300), normalizedAddress || null)
      .query(`
        insert into Patients (FullName, BirthDate, Gender, Phone, Address)
        output inserted.PatientID,
               inserted.FullName,
               inserted.BirthDate,
               inserted.Gender,
               inserted.Phone,
               inserted.Address
        values (@FullName, @BirthDate, @Gender, @Phone, @Address);
      `);

    res.status(201).json(result.recordset[0]);
  } catch (error) {
    console.error("Ошибка в POST /api/patients:", error);
    res.status(500).json({ error: "Не удалось создать пациента" });
  }
});
// PUT /api/appointments/:id
app.put("/api/appointments/:id", requireRole("admin", "doctor"), async (req, res) => {
  try {
    const appointmentId = parseInt(req.params.id, 10);
    const {
      patientId,
      doctorId,
      appointmentDate,
      appointmentTime,
      status
    } = req.body;

    if (isNaN(appointmentId)) {
      return res.status(400).json({ error: "Некорректный ID записи" });
    }

    if (!patientId || !doctorId || !appointmentDate || !appointmentTime || !status) {
      return res.status(400).json({ error: "Не заполнены обязательные поля" });
    }

    const normalizedTime =
      appointmentTime.length === 5 ? appointmentTime + ":00" : appointmentTime;

    const exists = await pool
      .request()
      .input("AppointmentID", sql.Int, appointmentId)
      .query(`
        select AppointmentID
        from Appointments
        where AppointmentID = @AppointmentID;
      `);

    if (!exists.recordset.length) {
      return res.status(404).json({ error: "Запись не найдена" });
    }

    const conflictCheck = await pool
      .request()
      .input("AppointmentID", sql.Int, appointmentId)
      .input("DoctorID", sql.Int, doctorId)
      .input("AppointmentDate", sql.Date, appointmentDate)
      .input("AppointmentTime", sql.VarChar(8), normalizedTime)
      .query(`
        select top 1 AppointmentID
        from Appointments
        where DoctorID = @DoctorID
          and AppointmentDate = @AppointmentDate
          and AppointmentTime = cast(@AppointmentTime as time)
          and AppointmentID <> @AppointmentID
          and Status <> N'Отменен';
      `);

    if (conflictCheck.recordset.length > 0) {
      return res.status(409).json({ error: "Это время у врача уже занято" });
    }

    await pool
      .request()
      .input("AppointmentID", sql.Int, appointmentId)
      .input("PatientID", sql.Int, patientId)
      .input("DoctorID", sql.Int, doctorId)
      .input("AppointmentDate", sql.Date, appointmentDate)
      .input("AppointmentTime", sql.VarChar(8), normalizedTime)
      .input("Status", sql.NVarChar(50), status)
      .query(`
        update Appointments
        set
          PatientID = @PatientID,
          DoctorID = @DoctorID,
          AppointmentDate = @AppointmentDate,
          AppointmentTime = cast(@AppointmentTime as time),
          Status = @Status
        where AppointmentID = @AppointmentID;
      `);

    res.json({ message: "Запись успешно обновлена" });
  } catch (error) {
    console.error("Ошибка в PUT /api/appointments/:id:", error);
    res.status(500).json({ error: "Не удалось обновить запись" });
  }
});

// PATCH /api/appointments/:id/cancel
app.patch("/api/appointments/:id/cancel", async (req, res) => {
  try {
    const appointmentId = parseInt(req.params.id, 10);

    if (isNaN(appointmentId)) {
      return res.status(400).json({ error: "Некорректный ID записи" });
    }

    const result = await pool
      .request()
      .input("AppointmentID", sql.Int, appointmentId)
      .query(`
        update Appointments
        set Status = N'Отменен'
        where AppointmentID = @AppointmentID;

        select @@ROWCOUNT as AffectedRows;
      `);

    if (!result.recordset[0].AffectedRows) {
      return res.status(404).json({ error: "Запись не найдена" });
    }

    res.json({ message: "Запись отменена" });
  } catch (error) {
    console.error("Ошибка в PATCH /api/appointments/:id/cancel:", error);
    res.status(500).json({ error: "Не удалось отменить запись" });
  }
});
// GET /api/payments
app.get("/api/payments",
  requireRole("admin", "accountant"),
  async (req, res) => {
  try {
    const result = await pool.request().query(`
      select
        pay.PaymentID,
        pay.Amount,
        pay.PaymentDate,
        pay.PaymentMethod,
        p.PatientID,
        p.FullName as PatientName,
        d.DoctorID,
        d.FullName as DoctorName,
        v.VisitID,
        v.VisitDate
      from Payments pay
      inner join Visits v on pay.VisitID = v.VisitID
      inner join Appointments a on v.AppointmentID = a.AppointmentID
      inner join Patients p on a.PatientID = p.PatientID
      inner join Doctors d on a.DoctorID = d.DoctorID
      order by pay.PaymentDate desc, pay.PaymentID desc;
    `);

    res.json(result.recordset);
  } catch (error) {
    console.error("Ошибка в /api/payments:", error.message);
    res.status(500).json({ error: "Не удалось получить оплаты" });
  }
});
// POST /api/payments
app.post("/api/payments", async (req, res) => {
  try {
    const { visitId, amount, paymentDate, paymentMethod } = req.body;

    if (!visitId || !amount || !paymentDate || !paymentMethod) {
      return res.status(400).json({ error: "Не все поля заполнены" });
    }

    if (Number(amount) <= 0) {
      return res.status(400).json({ error: "Сумма должна быть больше 0" });
    }

    const visitCheck = await pool
      .request()
      .input("VisitID", sql.Int, visitId)
      .query(`
        select top 1 VisitID
        from Visits
        where VisitID = @VisitID;
      `);

    if (!visitCheck.recordset.length) {
      return res.status(404).json({ error: "Посещение не найдено" });
    }

    const result = await pool
      .request()
      .input("VisitID", sql.Int, visitId)
      .input("Amount", sql.Decimal(10, 2), Number(amount))
      .input("PaymentDate", sql.Date, paymentDate)
      .input("PaymentMethod", sql.NVarChar(50), paymentMethod)
      .query(`
        insert into Payments (VisitID, Amount, PaymentDate, PaymentMethod)
        values (@VisitID, @Amount, @PaymentDate, @PaymentMethod);

        select scope_identity() as PaymentID;
      `);

    res.status(201).json({
      message: "Оплата успешно добавлена",
      PaymentID: Number(result.recordset[0].PaymentID)
    });
  } catch (error) {
    console.error("Ошибка в POST /api/payments:", error);
    res.status(500).json({ error: "Не удалось добавить оплату" });
  }
});

app.get("/", (req, res) => {
  res.sendFile(path.join(__dirname, "public", "index.html"));
});
startServer();