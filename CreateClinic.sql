use ClinicDB;
go

create table Departments (
    DepartmentID int identity(1,1) primary key,
    DepartmentName nvarchar(100) not null
);
go

create table Patients (
    PatientID int identity(1,1) primary key,
    FullName nvarchar(100) not null,
    BirthDate date not null,
    Gender nvarchar(10) not null,
    Phone nvarchar(20) not null,
    Address nvarchar(200) null
);
go

create table Doctors (
    DoctorID int identity(1,1) primary key,
    FullName nvarchar(100) not null,
    Specialization nvarchar(100) not null,
    Phone nvarchar(20) not null,
    DepartmentID int not null,
    constraint FK_Doctors_Departments
        foreign key (DepartmentID) references Departments(DepartmentID)
);
go

create table Appointments (
    AppointmentID int identity(1,1) primary key,
    PatientID int not null,
    DoctorID int not null,
    AppointmentDate date not null,
    AppointmentTime time not null,
    Status nvarchar(30) not null,
    constraint FK_Appointments_Patients
        foreign key (PatientID) references Patients(PatientID),
    constraint FK_Appointments_Doctors
        foreign key (DoctorID) references Doctors(DoctorID)
);
go

create table Visits (
    VisitID int identity(1,1) primary key,
    AppointmentID int not null unique,
    VisitDate date not null,
    Complaints nvarchar(255) null,
    Notes nvarchar(255) null,
    constraint FK_Visits_Appointments
        foreign key (AppointmentID) references Appointments(AppointmentID)
);
go

create table Diagnoses (
    DiagnosisID int identity(1,1) primary key,
    VisitID int not null,
    DiagnosisName nvarchar(150) not null,
    Treatment nvarchar(255) null,
    constraint FK_Diagnoses_Visits
        foreign key (VisitID) references Visits(VisitID)
);
go

create table LabTests (
    TestID int identity(1,1) primary key,
    VisitID int not null,
    TestName nvarchar(150) not null,
    Result nvarchar(255) null,
    TestDate date not null,
    constraint FK_LabTests_Visits
        foreign key (VisitID) references Visits(VisitID)
);
go

create table Payments (
    PaymentID int identity(1,1) primary key,
    VisitID int not null,
    Amount decimal(10,2) not null,
    PaymentDate date not null,
    PaymentMethod nvarchar(50) not null,
    constraint FK_Payments_Visits
        foreign key (VisitID) references Visits(VisitID)
);
go