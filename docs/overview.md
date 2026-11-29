# GrowBuddy — Backend and Database Blueprint

A single-document picture of the GrowBuddy server: its shape, its data model,
every endpoint it serves, and every behaviour that is actually implemented.
Written to be handed to a reviewer who has not seen the code.

_Describes the tree as of 2026-10-11. Schema at Alembic revision `0009`._

**Companion documents.** `docs/DATABASE.md` is the table-by-table reference —
every column, every constraint, and what deleting a row takes with it. This
file is the layer above: architecture, control flow, authorisation, the API
surface, and what is and is not built. `docs/PROJECT.md` carries the state of
the machine and the traps in the environment.

**For the reviewer in a hurry:** the three sections most worth your attention
are [Authorisation](#5-authorisation--who-may-do-what),
[The approval model](#6-the-approval-model) and
[Open questions and known gaps](#13-open-questions-and-known-gaps). The last
one is an honest list, not a defence.

---

## 1. At a glance

|                      |                                                                                                       |
| -------------------- | ----------------------------------------------------------------------------------------------------- |
| Language / framework | Python 3.12.3, FastAPI 0.115.6, SQLAlchemy 2.0.36 (typed `Mapped[...]` models), Pydantic 2.10.4       |
| Database             | PostgreSQL 18 via `psycopg` 3.2.3; SQLite for the test suite                                          |
| Auth libraries       | `bcrypt` 4.2.1, `pyjwt` 2.10.1, `google-auth` 2.37.0                                                  |
| Schema ownership     | Alembic 1.14.0, revisions `0001`–`0009`. The app **never** migrates on boot                           |
| Auth                 | JWT bearer tokens (HS256), bcrypt passwords, phone OTP, Google ID tokens                              |
| Tables               | 16 tables, 1 view (`class_roster`), plus Alembic's `alembic_version`                                  |
| Endpoints            | 42 under `/api/v1`, plus `GET /health`                                                                |
| Roles                | `teacher`, `student` (in practice a parent), `principal` (the school admin)                           |
| Tests                | 14 modules under `backend/tests/`; last recorded green at 270 tests on 2026-09-27 (`docs/PROJECT.md`) |

Run it from `backend/`:

```powershell
.venv\Scripts\python.exe -m uvicorn app.main:app --host 0.0.0.0 --port 8080 --reload
```

---

## 2. Architecture

Three layers, and the rule that keeps them apart: **routers decide who is
asking, services decide what happens, and only one of the two owns the
transaction.** Routers commit; services flush. That is what lets a teacher's
request and a principal's direct action run the same code and still be one
atomic unit each.

```mermaid
graph TD
    APP["Flutter app<br/>phone, web, desktop"]
    MAIN["app/main.py<br/>FastAPI, CORS, error shaping"]

    APP -->|"HTTPS + Bearer JWT"| MAIN

    MAIN --> DEPS["app/deps.py<br/>get_current_user"]
    MAIN --> R1["routers/auth.py"]
    MAIN --> R2["routers/classes.py"]
    MAIN --> R3["routers/subjects.py"]
    MAIN --> R4["routers/attendance.py"]
    MAIN --> R5["routers/teachers.py"]
    MAIN --> R6["routers/guardians.py"]
    MAIN --> R7["routers/approvals.py"]

    DEPS --> SEC["app/security.py<br/>JWT, bcrypt, OTP hashing"]

    R1 --> GA["app/google_auth.py"]
    R1 --> ACC["app/accounts.py"]
    R2 --> ACL["app/access.py<br/>the authorisation rules"]
    R3 --> ACL
    R4 --> ACL
    R5 --> ACL
    R6 --> ACL
    R7 --> ACL

    R2 --> SCH["app/school.py<br/>the four acts"]
    R2 --> APV["app/approvals.py<br/>request queue"]
    R7 --> APV
    APV --> SCH
    SCH --> SM["app/student_mapping.py<br/>parent to pupil"]
    R1 --> SM
    SCH --> CODES["app/codes.py<br/>U_, TR_, CL_, ST_, S_ ids"]
    APV --> NOTE["app/notifications.py"]
    SM --> NOTE

    ACL --> MODELS["app/models.py<br/>16 tables"]
    SCH --> MODELS
    NOTE --> MODELS
    MODELS --> DB["app/database.py<br/>engine, session, class_roster view"]
    DB --> PG[("PostgreSQL 18")]

    MIG["app/migrations.py"] -->|"checks only, refuses stale"| PG
    MAIN --> MIG
    ALE["alembic/versions<br/>0001 to 0009"] -->|"alembic upgrade head"| PG
```

### Module responsibilities

| Module                      | Lines | What it owns                                                                      |
| --------------------------- | -----:| --------------------------------------------------------------------------------- |
| `app/models.py`             | 1033  | Every table, every constraint, and the reasoning for each in docstrings           |
| `app/schemas.py`            | 1079  | Pydantic request/response shapes, phone and email normalisation, field validation |
| `app/routers/classes.py`    | 811   | Classes and pupils: reads, and the four acts that change them                     |
| `app/routers/auth.py`       | 636   | Sign-up, login, OTP, Google, profile, verified contact changes                    |
| `app/school.py`             | 378   | Create/delete class, register/remove pupil — the shared implementation            |
| `app/routers/teachers.py`   | 333   | Teacher record: details, experience, subject assignment                           |
| `app/approvals.py`          | 321   | Raising requests, approving, rejecting, and the wording of both                   |
| `app/student_mapping.py`    | 279   | Matching parent accounts to pupils by verified contact                            |
| `app/routers/approvals.py`  | 277   | The queue and the notification tab                                                |
| `app/access.py`             | 258   | **All** role and scope decisions                                                  |
| `app/routers/attendance.py` | 230   | Taking the register, reading it, summarising a pupil                              |
| `app/notifications.py`      | 215   | Writing notices, and the stored sentences                                         |
| `app/routers/guardians.py`  | 210   | Staff-made parent↔pupil links                                                     |
| `app/routers/subjects.py`   | 187   | Subjects and the two-way approval check                                           |
| `app/migrations.py`         | 99    | Alembic from Python; refuses to serve a stale schema                              |
| `app/codes.py`              | 93    | Readable ids from a counter table, race-safe                                      |
| `app/config.py`             | 73    | Settings, and the startup refusal for unsafe dev flags                            |
| `app/database.py`           | 64    | Engine, session factory, the `class_roster` view handle                           |
| `app/deps.py`               | 41    | `CurrentUser` and `DbSession`                                                     |
| `app/accounts.py`           | 40    | User and teacher-profile creation                                                 |
| `app/google_auth.py`        | 67    | Google ID-token verification                                                      |
| `app/security.py`           | 67    | Password hashing, JWT, OTP generation and hashing                                 |

### Request lifecycle

```mermaid
sequenceDiagram
    autonumber
    participant App as Flutter app
    participant API as FastAPI
    participant Dep as deps.get_current_user
    participant Acl as access.py
    participant Svc as school.py / approvals.py
    participant DB as PostgreSQL

    App->>API: request with Authorization Bearer
    API->>Dep: resolve credentials
    Dep->>Dep: decode_access_token
    Dep->>DB: SELECT user by U_ id
    alt token bad, user missing, or inactive
        Dep-->>App: 401 Not authenticated
    else valid
        Dep-->>API: User
    end
    API->>Acl: is_principal / require_teacher / readable_class
    alt out of scope
        Acl-->>App: 404 (never 403, so ids stay secret)
    else in scope
        Acl-->>API: Teacher or None (None means school-wide)
    end
    API->>Svc: perform the act, or record the request
    Svc->>DB: INSERT / UPDATE, flush only
    API->>DB: commit (commit_or_409 turns a unique index into a message)
    API-->>App: ActionResult, status "done" or "pending"
```

Two details in that diagram are deliberate design decisions, not accidents:

- **404 rather than 403 for anything out of scope.** A teacher asking for a
  colleague's class, or a parent for another child, is told it does not exist.
  A 403 would confirm the id is real and let the API be walked for ids.
- **`ActionResult` has one shape for both outcomes.** `status: "done"` with the
  thing that changed, or `status: "pending"` with the request that was filed.
  The app reads one response and does not have to reimplement the rule about
  who needs approval in order to know what happened.

### Error handling

`main.py` installs one validation handler that collapses FastAPI's nested
`RequestValidationError` list into a single sentence (`"name: field required |
date_of_birth: is invalid"`), because the app drops `detail` straight into a
SnackBar and the default payload renders as noise.

`school.commit_or_409()` wraps the commit: an `IntegrityError` from a unique
index becomes a 409 with a human message rather than a 500. The routers also
check for duplicates *before* writing — the index is the backstop for two
devices racing, not the primary check.

---

## 3. Data model

16 tables and one view. The diagrams below are split by concern; every column
and constraint is in `docs/DATABASE.md`.

> Composite primary keys are noted under each diagram — the ER notation here
> marks one key per attribute for compatibility with older Mermaid renderers.

### 3.1 People: accounts, staff, parents

```mermaid
erDiagram
    users ||--o| teachers : "is, when a teacher"
    users ||--o{ student_mapping : "may see pupils through"
    teachers ||--o{ teacher_experience : "has previous posts"
    teachers ||--o{ teacher_subjects : "teaches"
    subjects ||--o{ teacher_subjects : "is taught by"
    users ||--o{ otp_codes : "logs in by phone with"
    users ||--o{ contact_change_codes : "proves a new contact with"
    users ||--o{ password_reset_codes : "would reset with"

    users {
        string user_id PK
        uuid uuid
        string full_name
        string email
        string phone
        string password_hash
        string google_id
        string role
        boolean is_phone_verified
        boolean is_email_verified
        boolean is_active
        datetime created_at
    }

    teachers {
        string teacher_id PK
        string user_id FK
        uuid uuid
        date date_of_birth
        string highest_qualification
        string address
        string relationship_status
        string aadhaar_number
        string emergency_contact_name
        string emergency_contact_phone
        datetime created_at
        datetime updated_at
    }

    teacher_experience {
        int id PK
        string teacher_id FK
        string school_name
        string school_address
        numeric years
    }

    teacher_subjects {
        string teacher_id PK
        string subject_id PK
        string assigned_by_user_id FK
        datetime created_at
    }

    otp_codes {
        int id PK
        string phone
        string code_hash
        datetime expires_at
        int attempts
        datetime consumed_at
    }

    contact_change_codes {
        int id PK
        string user_id FK
        string channel
        string new_value
        string code_hash
        datetime expires_at
        int attempts
        datetime consumed_at
    }

    password_reset_codes {
        int id PK
        string email
        string code_hash
        datetime expires_at
        int attempts
        datetime verified_at
        datetime consumed_at
    }
```

`teacher_subjects` is keyed on the pair `(teacher_id, subject_id)`.

Points a reviewer should test:

- **`users.email` and `users.phone` are both unique and both nullable.** Every
  account ends up with both; whichever one they signed up with is set
  immediately and the app asks for the other. `needs_contact_details` is how
  it knows to ask.
- **`role` is nullable.** Google and phone sign-ins cannot tell us whether
  someone is staff or a parent, so the role is chosen afterwards. Everything
  downstream must cope with a roleless account.
- **`teachers` holds no name or phone.** They are on `users` and joined in, so
  a profile cannot disagree with the account someone logs in with.
- **Every `teachers` column is nullable**, because teacher rows predate the
  profile and a migration could not retroactively collect a date of birth.
  `missing_profile_fields` reports what the app should still ask for. Aadhaar
  is excluded from that list on purpose — it is the one field a teacher may
  reasonably refuse.
- **Aadhaar never leaves the server in full.** `TeacherOut` exposes
  `aadhaar_last4` only.
- **Three separate code tables, not one with a `purpose` column.** An
  `otp_codes` row is redeemable for a full login token and `/auth/otp/verify`
  finds the account *from the number in the request*; a shared table would let
  a code issued to prove a new number be spent logging into whoever already
  holds it. See §4.3.

### 3.2 The school: classes, pupils, subjects, attendance

```mermaid
erDiagram
    teachers ||--o{ classes : "is class teacher of"
    teachers ||--o{ class_teachers : "co-teaches through"
    classes ||--o{ class_teachers : "has extra teachers in"
    classes ||--o{ students : "holds"
    students ||--o{ attendance : "is marked in"
    classes ||--o{ attendance : "register taken for"
    teachers ||--o{ attendance : "took"
    students ||--o{ student_mapping : "is visible through"
    teachers ||--o{ subjects : "proposed"

    classes {
        string class_id PK
        uuid uuid
        string teacher_id FK
        string name
        int color_slot
        datetime created_at
    }

    class_teachers {
        string class_id PK
        string teacher_id PK
        string assigned_by_user_id FK
        datetime created_at
    }

    students {
        string student_id PK
        uuid uuid
        string class_id FK
        string name
        date date_of_birth
        string gender
        string address
        string photo_path
        string mother_name
        string mother_mobile
        string mother_email
        string father_name
        string father_mobile
        string father_email
        string guardian_name
        string guardian_relation
        string guardian_mobile
        string guardian_address
        datetime created_at
    }

    student_mapping {
        string user_id PK
        string student_id PK
        string relationship
        string source
        string linked_by_user_id FK
        datetime created_at
    }

    subjects {
        string subject_id PK
        uuid uuid
        string name
        string status
        string proposed_by_teacher_id FK
        string approved_by_user_id FK
        datetime approved_at
        datetime created_at
    }

    attendance {
        int id PK
        string student_id FK
        string class_id FK
        string teacher_id FK
        date date
        string status
        datetime created_at
        datetime updated_at
    }
```

`class_teachers` is keyed on `(class_id, teacher_id)`; `student_mapping` on
`(user_id, student_id)`.

Points a reviewer should test:

- **One owner plus a set.** `classes.teacher_id` is the *class teacher* and is
  **nullable** — an unassigned class created in August is a real thing, not a
  broken row. Co-teachers live in `class_teachers`, and the owner is
  deliberately **not** repeated there. `access.teacher_class_ids()` is the only
  place that unions the two halves; anything writing `teacher_id ==` about a
  class is a bug.
- **`uq_classes_teacher_name`** is a unique expression index on
  `(teacher_id, lower(name))`. Two teachers may each have a "Nursery". Note
  that `reject_duplicate_class_name` compares a null owner with `IS NULL`,
  because `= NULL` is never true and would have let two unassigned "Nursery"
  classes through.
- **No roll-number column.** Roll numbers come from the `class_roster` view in
  registration order, so they cannot drift (§3.4).
- **`uq_students_same_child`** is the duplicate rule: a unique index on class,
  `lower(name)`, date of birth, `lower(address)`, both parents' `lower(name)`,
  and all four parent contacts. Twins share everything but the name, which is
  why the name is part of the key. Optional text is stored as `""` rather than
  `NULL` precisely so this index works — two `NULL`s compare as distinct.
- **`attendance` stores `class_id` as well as `student_id`**, recording the
  class the mark was taken in, so moving a pupil later cannot rewrite where
  they were last term. `(student_id, date)` is unique, so re-marking is an
  update, not a conflict.
- **`subjects.status`** is `pending` or `approved`, which is what makes a
  teacher's proposal a real, listable row rather than a message held somewhere
  else.

### 3.3 Approvals, notifications and counters

```mermaid
erDiagram
    teachers ||--o{ change_requests : "raised"
    users ||--o{ change_requests : "decided"
    classes ||--o{ change_requests : "is the target of"
    students ||--o{ change_requests : "is the target of"
    change_requests ||--o{ notifications : "is actionable in"
    users ||--o{ notifications : "receives"

    change_requests {
        int id PK
        uuid uuid
        string kind
        string status
        string requested_by_teacher_id FK
        string requested_by_name
        string class_id FK
        string student_id FK
        string summary
        json payload
        string decided_by_user_id FK
        datetime decided_at
        string decision_note
        datetime created_at
    }

    notifications {
        int id PK
        uuid uuid
        date date
        time time
        string source
        string audience
        string user_id FK
        string message
        int request_id FK
        datetime read_at
        datetime created_at
    }

    id_counters {
        string prefix PK
        int last_value
    }
```

Points a reviewer should test:

- **`change_requests.payload` is the request's own copy** of what to do on
  approval — the class name and colour, or the whole register-student form —
  because by the time it is granted the teacher may be offline or gone. It is
  re-validated when it runs.
- **`requested_by_name` is denormalised on purpose.** The teacher link is
  `SET NULL`, so a queue reading "somebody wanted this class deleted" would be
  one nobody could act on.
- **Notification messages are stored, not generated at read time.** "Asha Rao
  requests approval for removal of Nursery" must still say that next month,
  after Nursery is gone and Asha has left. A template filled from live rows
  would quietly rewrite history — and the history is the only reason to keep
  the row.
- **`ck_notifications_addressed`** enforces that a `user` notice has a
  recipient and a `broadcast` has none. `read_at` is per row, which is why
  `notify_principals` writes one row per principal rather than one broadcast:
  two principals each mark their own copy read.
- **`id_counters`** is why ids are race-safe: one row per prefix, bumped with a
  single `UPDATE ... RETURNING`. PostgreSQL locks the row for the rest of the
  transaction, so a second writer waits and gets the next number — and if the
  insert that took a number rolls back, the bump rolls back with it. "Highest
  id plus one" would hand two simultaneous writers the same id. Numbers are
  never reused, which is what lets a restored class file bring pupils back
  under their old ids.

Id prefixes: `U_` users, `TR_` teachers, `CL_` classes, `ST_` students, `S_`
subjects — all six digits, e.g. `ST_000001`. `attendance`,
`change_requests`, `notifications` and `teacher_experience` use integers
instead, because nobody quotes one of those rows by id.

### 3.4 The `class_roster` view

```sql
CREATE VIEW class_roster AS
SELECT
    c.class_id   AS class_id,
    c.name       AS class_name,
    ROW_NUMBER() OVER (
        PARTITION BY s.class_id
        ORDER BY s.student_id
    )            AS roll_number,
    s.name       AS student_name,
    c.teacher_id AS teacher_id,
    s.student_id AS student_id
FROM students AS s
JOIN classes AS c ON c.class_id = s.class_id;
```

A view, not a table, because roll numbers are **derived**. Stored, every
registration, rename or departure would mean rewriting a whole class's numbers,
and one missed rewrite would leave two children sharing a number. Computed on
every read, they cannot drift.

Revision `0009` changed the ordering from alphabetical to `s.student_id`
(registration order): alphabetically, a new pupil could take roll 1 and push
every classmate down one. Now a new pupil gets the next number and nobody
else's changes. Removing a pupil still closes the gap behind them.

**One trap worth flagging to the reviewer:** the view's `teacher_id` column is
`classes.teacher_id`, so it names the *owner* and knows nothing of
co-teachers. It is no longer a scope to filter by — `list_students` filters by
`class_id` from `teacher_class_ids()` for exactly this reason.

### 3.5 Deletion behaviour

Foreign keys split cleanly into two intents:

| Intent                                  | Action     | Examples                                                                                                                                                                                             |
| --------------------------------------- | ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| The row has nothing left to be about    | `CASCADE`  | `teachers→users`, `students→classes`, `attendance→students`, `notifications→users`, `contact_change_codes→users`                                                                                     |
| "Who did this" is history worth keeping | `SET NULL` | `subjects.proposed_by_teacher_id`, `attendance.teacher_id`, `change_requests.requested_by_teacher_id`, `change_requests.decided_by_user_id`, every `assigned_by_user_id`, `notifications.request_id` |

A teacher leaving the school must not take the school's subject list or
attendance history with them. That is the whole rule.

**But `school.py` deletes children explicitly rather than relying on the
cascade**, and the reason is worth a reviewer's eye: PostgreSQL honours
`ON DELETE CASCADE`, but SQLite — which the test suite runs on — ignores
foreign key actions unless every connection enables them. Relying on the
cascade would leave orphans that only ever appeared in production.
`delete_class()` removes mappings, then students, then the class;
`delete_student()` removes attendance, then mappings, then the pupil.

---

## 4. Identity and authentication

### 4.1 The four ways in

```mermaid
graph TD
    START["App opens"] --> CHOICE{"How does<br/>the user sign in?"}

    CHOICE -->|"email or phone<br/>+ password"| PW["POST /auth/signup<br/>POST /auth/login"]
    CHOICE -->|"phone + OTP"| OTP["POST /auth/otp/request<br/>POST /auth/otp/verify"]
    CHOICE -->|"Google button"| GG["POST /auth/google"]

    PW --> PWV["bcrypt verify<br/>one message for<br/>wrong user and wrong password"]
    OTP --> OTPV["bcrypt-hashed 6-digit code<br/>5 min, 5 attempts, 30s cooldown<br/>older codes retired"]
    GG --> GGV["google_auth.verify_google_id_token<br/>signature, expiry, issuer, aud"]

    PWV --> TOK
    OTPV --> NEWACC{"account for<br/>this number?"}
    NEWACC -->|"no"| CREATE["create it:<br/>OTP login doubles as sign-up<br/>is_phone_verified = true"]
    NEWACC -->|"yes"| MARK["is_phone_verified = true"]
    CREATE --> TOK
    MARK --> TOK

    GGV --> MATCH{"match on<br/>google_id sub?"}
    MATCH -->|"yes"| SYNC["sync name and verified email"]
    MATCH -->|"no"| EMAIL{"verified email<br/>matches an account?"}
    EMAIL -->|"yes"| LINK["link google_id<br/>to the existing account"]
    EMAIL -->|"no"| NEW2["create account<br/>is_email_verified from Google"]
    SYNC --> TOK
    LINK --> TOK
    NEW2 --> TOK

    TOK["security.create_access_token<br/>JWT HS256, sub = U_ id, 7 days"] --> MAP["student_mapping.sync_user<br/>find this account's pupils"]
    MAP --> OUT["TokenResponse:<br/>token, UserOut, is_new_user"]

    OUT --> GAPS{"profile<br/>complete?"}
    GAPS -->|"needs_account_type"| ROLE["PATCH /auth/me<br/>pick teacher or parent"]
    GAPS -->|"needs_contact_details"| CONTACT["PATCH /auth/me<br/>add the other contact"]
    GAPS -->|"yes"| HOME["dashboard"]
```

**Google sign-in is verified server-side, and that is the point.** The app
hands over an ID token — a JWT Google itself signed — and
`verify_google_id_token` checks the signature against Google's published keys,
the expiry, the issuer, and that the `aud` claim is one of our configured
client IDs. Trusting a client-supplied email instead is the classic way this
feature gets built insecurely: anyone with curl could then log in as anybody.

The account is keyed on Google's `sub` claim, never on the email, because
emails are reassignable and users change theirs — `sub` cannot. An
**unverified** Google email is never used to find or fill in an account; if one
collides with an existing address the request is refused with a 409 telling the
user to log in with their password, because linking on an unverified claim
would hand over somebody else's account.

### 4.2 Tokens

JWT, HS256, `sub` = the `U_` id, 7-day expiry, read from an
`Authorization: Bearer` header by `deps.get_current_user`. There are **no
refresh tokens and no revocation list**; an inactive account is rejected on
every request because the dependency re-reads the user row.

`SECRET_KEY` empty means "generate a throwaway key at startup", so every
restart invalidates every token. Fine for development, and must be set before
deployment.

### 4.3 Verified contact changes

The flow a reviewer should look at hardest, because it is where an account can
be locked out or stolen.

```mermaid
sequenceDiagram
    autonumber
    participant U as Signed-in user
    participant API as /auth/me/contact
    participant CC as contact_change_codes
    participant USR as users
    participant SM as student_mapping

    U->>API: POST /request {channel, value}
    API->>API: refuse if it is already their value
    API->>USR: refuse if another account holds it (409)
    API->>CC: retire outstanding codes on this channel
    API->>CC: INSERT new_value + bcrypt(code), 5 min
    Note over USR: users is NOT touched here.<br/>The old contact still signs them in.
    API-->>U: code (logged, SMS/email not wired)

    U->>API: POST /verify {channel, otp}
    API->>CC: newest unconsumed row for this user + channel
    alt expired, consumed, or out of attempts
        API-->>U: 400 request a new one
    else wrong code
        API->>CC: attempts += 1
        API-->>U: 400 with attempts left
    else correct
        API->>USR: re-check nobody claimed it meanwhile (409)
        API->>CC: consumed_at = now
        API->>USR: write new_value, set verified flag
        API->>SM: carry_contact_change
        SM->>SM: replace the old value on mapped pupils' records
        SM->>SM: notify each pupil's class teachers
        SM->>SM: re-sync, picking up newly matching pupils
        API-->>U: UserOut
    end
```

Three decisions in there worth defending aloud:

1. **The new value is staged, not saved-and-flagged.** `users.phone` is what
   login looks an account up by. Writing an unproven number there and setting
   `is_phone_verified = false` records, too late, that nobody proved they can
   receive anything at it — one typo and the account is unreachable by the very
   flow the app opens on. Staging inverts it: until the code is redeemed the
   old contact still signs them in, and an abandoned change costs nothing.
2. **The committed value is read off the row, never re-read from the request.**
   The value proved is the value written.
3. **Uniqueness is checked twice** — when the code is sent, so the user is not
   left waiting for a code that can never be redeemed, and again at verify,
   because somebody may have claimed the address in between.

Note the asymmetry with `PATCH /auth/me`: that route *can* set an email or
phone, but clears the verified flag, because a value typed into a form proves
nothing. Only this flow, OTP login, or Google sets a verified flag — and only a
verified contact can map an account to a pupil.

### 4.4 Development-only settings

`OTP_DEBUG_RETURN` returns the OTP in the API response, which is the only
reason phone login works before an SMS provider exists. Left on outside
development it is **a full account takeover of every phone account**: anyone
can request a code for a number they do not own and read it out of the
response.

`Settings.check_safe_for_environment()` therefore makes the server **refuse to
start** when `ENVIRONMENT` is anything but development and the flag is on. A
warning in a log nobody reads is how this reaches production.

---

## 5. Authorisation — who may do what

Every role and scope decision is in `app/access.py`. Nothing else should make
one. The shape to notice is `reader_scope()`: it returns the teacher to filter
a query by, or **`None` meaning school-wide**. Deciding that once, by role,
means a caller cannot read across the whole school because it forgot to narrow.

```mermaid
graph TD
    REQ["Authenticated request"] --> ROLE{"user.role"}

    ROLE -->|"principal"| P["School-wide.<br/>reader_scope returns None"]
    ROLE -->|"teacher"| T["require_teacher returns the TR_ row"]
    ROLE -->|"student (a parent)"| G["guardian_student_ids<br/>from student_mapping"]
    ROLE -->|"null"| NR["Refused by require_teacher<br/>or require_staff"]

    T --> TC["teacher_class_ids =<br/>classes owned UNION class_teachers"]
    G --> GC["guardian_class_ids =<br/>classes their children are in"]

    P --> READ["readable_class / readable_student"]
    TC --> READ
    GC --> READ
    READ --> OK["the row, or 404 if out of scope"]
```

### Capability matrix

| Capability                                | Principal        | Teacher                      | Parent       |
| ----------------------------------------- |:----------------:|:----------------------------:|:------------:|
| See every class / pupil in the school     | yes              | —                            | —            |
| See own classes (owned **and** co-taught) | n/a              | yes                          | —            |
| See own children only                     | —                | —                            | yes          |
| Create a class                            | does it          | **asks**                     | —            |
| Rename / recolour a class                 | does it          | class teacher only           | —            |
| Delete a class                            | does it          | **asks**                     | —            |
| Register a pupil                          | does it          | does it (principal notified) | —            |
| Edit a pupil's details                    | does it          | does it                      | —            |
| Remove a pupil                            | does it          | **asks**                     | —            |
| Read the class roster                     | yes              | yes                          | **no**       |
| Choose who teaches a class                | yes              | —                            | —            |
| Assign the class teacher                  | yes              | —                            | —            |
| Take the register                         | **no**           | yes                          | —            |
| Read attendance                           | yes              | own classes                  | own children |
| Add a subject                             | approved at once | **proposes**                 | —            |
| Approve / delete a subject                | yes              | —                            | —            |
| Assign subjects to a teacher              | yes              | —                            | —            |
| List every teacher                        | yes              | —                            | —            |
| Read / edit a teacher record              | anyone's         | own (`me`)                   | —            |
| Link / unlink a parent to a pupil         | yes              | yes                          | —            |
| See who is linked to a pupil              | yes              | yes                          | **no**       |
| See the approval queue                    | all requests     | own requests                 | **no**       |
| Approve / reject a request                | yes              | —                            | —            |
| Read own notifications                    | yes              | yes                          | yes          |

Four entries in that table are decisions rather than mechanics, and each has a
reason a reviewer can push on:

- **The principal cannot take the register.** `require_teacher` refuses them
  because they have no `TR_` row at all — but the real argument is that
  attendance is a first-hand observation, and an admin recording one they did
  not make is how a register stops being evidence.
- **The class roster is staff-only.** Once a linked parent could reach their
  child's class through `readable_class`, `readable_class` alone would have
  handed them every pupil in the class by name and roll number — a list of
  other people's children. The explicit `require_staff` line is the guard.
- **Reading attendance narrows a parent to their own children before anything
  else**, applied once at the top of the handler rather than per branch.
  Otherwise asking by `class_id` alone would return the whole register: every
  classmate's name and whether they were absent. Reaching the class is not
  permission to read the other children in it.
- **A parent is not told who else is linked to their child.** That is a family
  matter and the app has no business reporting it.

---

## 6. The approval model

Four acts changed hands on 2026-09-20: the principal is the school's
administrator and creates classes, deletes them, registers pupils and removes
them outright. A teacher may start three of the four, but what they produce is
a `change_requests` row — and **nothing else in the database changes** until
somebody approves it. No half-created class, no provisional pupil, no count
that includes something not yet agreed. A teacher's dashboard after they ask
looks exactly as it did before.

```mermaid
stateDiagram-v2
    [*] --> pending : teacher raises it
    pending --> approved : principal approves
    pending --> rejected : principal rejects, with a reason
    approved --> [*]
    rejected --> [*]

    note right of pending
        Nothing else has changed yet.
        Every principal is notified.
        The same teacher cannot ask twice
        for the same thing (409).
    end note

    note right of approved
        The payload is re-validated NOW,
        against the school as it is now.
        Change + decision + notification
        are one transaction.
    end note

    note right of rejected
        Nothing executed, row not deleted.
        The teacher sees the answer and
        the reason in their own list.
    end note
```

```mermaid
sequenceDiagram
    autonumber
    participant T as Teacher
    participant CR as routers/classes.py
    participant AS as approvals.py
    participant N as notifications
    participant P as Principal
    participant AR as routers/approvals.py
    participant S as school.py

    T->>CR: DELETE /classes/CL_000004
    CR->>CR: taught_class — is it theirs at all?
    CR->>CR: reject a duplicate pending ask (409)
    CR->>AS: raise_request(kind=class_delete, summary, class_id)
    AS->>N: notify EVERY principal, one row each
    CR-->>T: 202 status "pending" + the request

    P->>AR: GET /requests?status=pending
    AR-->>P: the queue, newest first
    P->>AR: POST /requests/12/approve
    AR->>AS: approve(request, decided_by)
    AS->>AS: refuse a second answer (409)
    alt the target is gone
        AS-->>P: 409 — can only be rejected now
    else still valid
        AS->>S: delete_class — full validation, as if new
        AS->>AS: status=approved, decided_by, decided_at
        AS->>N: notify the teacher who asked
        AR->>AR: ONE commit for all of it
        AR-->>P: 200 ActionResult "done" + what it produced
    end
```

What the design turns on:

- **Execution is late, and validated again.** A class name free when a teacher
  asked may be taken by the time the principal grants it. The payload is
  re-validated through `school.py` — the same code the direct call uses — so an
  approved request can never do something the direct call would have refused.
  A rejection at approval time is a normal outcome, not a bug.
- **Both sides are notified, with opposite directions.** Raising writes a
  notice to *every* principal, because any of them may answer. Answering writes
  one back to *the teacher who asked* — approved or not, and a rejection
  carries the reason, because "rejected" with no reason is how a teacher asks
  again tomorrow in the same words.
- **A second answer is refused with a 409.** Two principals opening the same
  queue is the ordinary case; without that check the second Approve would run
  the change twice.
- **A duplicate ask is refused with a 409.** A teacher who taps Delete again
  because nothing appeared to happen — which is exactly what "nothing changes
  until approved" looks like from their side — would otherwise fill the queue.
- **A teacher who has left is handled.** The decision is still recorded;
  `_tell_the_asker` silently does nothing when there is nobody to tell, because
  a null recipient would fail the `ck_notifications_addressed` CHECK and take
  the whole decision down with it.

**Registering a pupil stopped being a request on 2026-09-27.** Adding a pupil
destroys nothing and is undone by removing them — which still needs approval —
so the approval step was guarding the cheap direction and making a teacher wait
a day to take a register for a new child. The principal is told instead, with a
notice carrying no `request_id`, so it has no Approve or Reject on it: there is
nothing to decide. `REQUEST_STUDENT_ADD` remains a valid kind so that requests
raised before the change can still be answered, but **nothing raises one any
more** (see §13).

---

## 7. Parent-to-pupil mapping

The piece without which a parent's account can see nothing. The mother's and
father's mobile numbers and emails a teacher types into the register-student
form are the ones the parents log in with, so an account whose **verified**
phone or email equals one of them is mapped to that pupil.

```mermaid
graph TD
    C1["Case 1: the account existed first"] --> SS["sync_student<br/>on register / edit / restore"]
    C2["Case 2: the pupil existed first"] --> SU["sync_user<br/>on sign-up, login, OTP,<br/>role choice, contact change"]

    SS --> RULE
    SU --> RULE

    RULE{"role = student<br/>AND is_active<br/>AND a VERIFIED phone or email<br/>equals mother_ or father_ field"}

    RULE -->|"matches"| WANT["wanted: Mother / Father /<br/>Parent if one value is on both lines"]
    RULE -->|"no match"| NONE["nothing"]

    WANT --> REC["_reconcile against existing rows"]
    NONE --> REC

    REC --> ADD["add missing contact_match rows"]
    REC --> UPD["update a changed relationship"]
    REC --> DEL["delete contact_match rows<br/>that no longer match"]
    REC --> KEEP["NEVER touch source = staff rows"]
```

- **Verified only, and that is the safety.** The number on the record is the
  one the school collected, and a code has to reach it before an account can
  claim it. Typing a mother's number into a sign-up form proves nothing, and
  would otherwise hand a stranger a child's address and attendance.
- **Many-to-many both ways.** A parent may have two children at the school; a
  child's mother and father each have their own account and each see the same
  record.
- **Automatic rows are recomputed, staff rows are not.** Correcting a mistyped
  number on a record takes the child away from whoever that number belonged to.
  A link a staff member made by hand survives. Re-linking an automatic row by
  hand **promotes it to `staff`**, so a later change of number cannot remove
  it.
- **A parent changing their own number carries it onto the record.** Only a
  field holding exactly the old value is changed — a mapping made by email does
  not license overwriting a different number — and the class teachers are
  notified, falling back to the principal for a class nobody has been given yet.
- **An empty result is correct, not an error.** A parent who has just signed up
  sees "no children linked yet"; they have done nothing wrong and nothing they
  can do themselves.

Revision `0009` exists because this was quietly broken: logins stored
`+919876543210` while the register form stored whatever the teacher typed,
usually `9876543210`. The two never compared equal, so no parent was ever
mapped. The app now normalises every number to `+91...` on the way in, and the
migration rewrote the numbers already stored.

---

## 8. API surface

42 endpoints, all under `/api/v1` (`settings.api_prefix`), plus an unprefixed
`GET /health`. Every route except `/health` and the four unauthenticated auth
routes requires a bearer token.

### Auth — `routers/auth.py`

| Method | Path                       | Auth | Purpose                                                       |
| ------ | -------------------------- |:----:| ------------------------------------------------------------- |
| POST   | `/auth/signup`             | —    | Email-or-phone + password + role. 201 with a token            |
| POST   | `/auth/login`              | —    | Password login. One message for both failure modes            |
| POST   | `/auth/otp/request`        | —    | Issue a 6-digit code. 30s cooldown, older codes retired       |
| POST   | `/auth/otp/verify`         | —    | Redeem it. **Creates the account if the number is new**       |
| POST   | `/auth/google`             | —    | Verify a Google ID token; match on `sub`, then verified email |
| GET    | `/auth/me`                 | yes  | The current account                                           |
| PATCH  | `/auth/me`                 | yes  | Complete the profile: name, role, the other contact           |
| POST   | `/auth/me/contact/request` | yes  | Send a code to a new email or number (staged)                 |
| POST   | `/auth/me/contact/verify`  | yes  | Redeem it and move the contact onto the account               |

### Classes and pupils — `routers/classes.py`

| Method | Path                     | Who                      | Purpose                                                                                 |
| ------ | ------------------------ | ------------------------ | --------------------------------------------------------------------------------------- |
| GET    | `/classes`               | all roles, scoped        | Every class / own classes / children's classes                                          |
| POST   | `/classes`               | principal, teacher       | 201 `"done"` or 202 `"pending"`. Restores a class file's pupils in the same transaction |
| PATCH  | `/classes/{id}`          | class teacher, principal | Rename or recolour. No approval, by decision                                            |
| DELETE | `/classes/{id}`          | principal, teacher       | 200 `"done"` or 202 `"pending"`                                                         |
| GET    | `/classes/{id}/roster`   | **staff only**           | class id, class name, roll number, pupil name                                           |
| PUT    | `/classes/{id}/teachers` | principal                | The whole set. Class teacher preserved if still listed                                  |
| PATCH  | `/classes/{id}/teacher`  | principal                | Name the class teacher — **moves** the class                                            |
| GET    | `/students`              | all roles, scoped        | Every pupil / own classes' / own children                                               |
| POST   | `/students`              | **staff only**           | Register. Teacher's goes straight in; principal notified                                |
| PATCH  | `/students/{id}`         | staff                    | Full replace. A changed mobile notifies linked parents                                  |
| DELETE | `/students/{id}`         | principal, teacher       | 200 `"done"` or 202 `"pending"`                                                         |

`PUT /teachers` and `PATCH /teacher` sit side by side because they answer
different questions: "who takes this class" is a list, "who is the class
teacher" is one person. The `PATCH` form **drops** the outgoing class teacher
rather than demoting them — a reassigned class has to actually leave someone's
dashboard; `PUT` is how you say "both of them".

### Subjects — `routers/subjects.py`

| Method | Path                     | Who       | Purpose                                                                    |
| ------ | ------------------------ | --------- | -------------------------------------------------------------------------- |
| GET    | `/subjects`              | staff     | Principal sees all; a teacher sees approved plus their own proposals       |
| POST   | `/subjects`              | staff     | Principal's is approved at once; a teacher's lands `pending`               |
| POST   | `/subjects/{id}/approve` | principal | The second half of the two-way check. Idempotent                           |
| DELETE | `/subjects/{id}`         | principal | Removes a subject **or** refuses a proposal — the same act on the same row |

The request body is identical for both roles, so a teacher cannot ask for a
pre-approved proposal: there is no field to ask with, which is stronger than
checking one.

### Attendance — `routers/attendance.py`

| Method | Path                  | Who          | Purpose                                                              |
| ------ | --------------------- | ------------ | -------------------------------------------------------------------- |
| POST   | `/attendance`         | teacher only | One class, one day, every pupil, one request. Re-posting **updates** |
| GET    | `/attendance`         | all, scoped  | `class_id` or `student_id` required; optional `date`                 |
| GET    | `/attendance/summary` | all, scoped  | One pupil's totals and percentage                                    |

A register is marked in a single request because thirty pupils one at a time
would be thirty chances to fail halfway — and a half-marked day does not read
as "incomplete" later, it reads as "the rest were absent". Every pupil named
must actually be in that class. `percent_present` is `null` rather than `0`
for a pupil with no marks, because "0% attendance" is a claim and "not
recorded" is the truth.

### Teachers — `routers/teachers.py`

| Method | Path                            | Who               | Purpose                                                                   |
| ------ | ------------------------------- | ----------------- | ------------------------------------------------------------------------- |
| GET    | `/teachers`                     | principal         | Every teacher, assembled records                                          |
| GET    | `/teachers/{id\|me}`            | self or principal | One record: details, classes, subjects, experience, what is still missing |
| PATCH  | `/teachers/{id\|me}`            | self or principal | Only fields present in the request; an explicit null clears one           |
| POST   | `/teachers/{id}/experience`     | self or principal | Add a previous post; returns the whole record                             |
| DELETE | `/teachers/{id}/experience/{n}` | self or principal | 204                                                                       |
| PUT    | `/teachers/{id}/subjects`       | principal         | The whole set. **Approved subjects only**                                 |

`me` is *resolved* in a helper, not declared as its own route. A literal
`/teachers/me` path would work only as long as it stayed declared before
`/teachers/{id}` — a reordering of the file would silently start treating "me"
as a teacher id. `PATCH` distinguishes "left out" from "set to null" via
`model_fields_set`, without which a teacher could never clear an address they
entered by mistake.

### Guardian links — `routers/guardians.py`

| Method | Path                                 | Who            | Purpose                                                                   |
| ------ | ------------------------------------ | -------------- | ------------------------------------------------------------------------- |
| GET    | `/students/{id}/guardians`           | **staff only** | Who is linked, and whether each matches a contact on the record           |
| POST   | `/students/{id}/guardians`           | staff          | Link by **email or phone** — what staff have in front of them. Idempotent |
| DELETE | `/students/{id}/guardians/{user_id}` | staff          | 204. The account itself is untouched                                      |

For the exceptions automatic mapping cannot cover: a grandparent, or a parent
whose number is not on the record. The target must be an existing
**student-role** account; a teacher's or principal's is refused, because they
already see the pupil through their role and linking them would blur two very
different kinds of access into one table.

### Approvals and notifications — `routers/approvals.py`

| Method | Path                       | Who                | Purpose                                                         |
| ------ | -------------------------- | ------------------ | --------------------------------------------------------------- |
| GET    | `/requests`                | principal, teacher | Principal sees all; a teacher sees their own. `?status=pending` |
| POST   | `/requests/{id}/approve`   | principal          | Executes and returns what it produced                           |
| POST   | `/requests/{id}/reject`    | principal          | With an optional reason; nothing executed, row kept             |
| GET    | `/notifications`           | **all roles**      | Own notices plus broadcasts, newest first, with badge numbers   |
| POST   | `/notifications/{id}/read` | all                | Marks one read. A broadcast is refused with 409                 |
| POST   | `/notifications/read`      | all                | Mark all own notices read; broadcasts untouched                 |

`pending_requests` in the list response is the principal's queue depth and
**zero for everyone else** — a teacher has no business knowing how many
requests the school is sitting on. A broadcast cannot be marked read because
`read_at` is a column on the shared row: marking it would clear it for
everyone, and the per-recipient read state that would need is a table this
schema does not have.

---

## 9. Functionality implemented

Everything in this section works and is covered by tests.

**Accounts and identity**

- Sign-up with email **or** phone plus password, with a role
- Password login by either identifier, with normalisation so one person cannot
  end up with two accounts over formatting
- Phone OTP login that doubles as sign-up: bcrypt-hashed codes, 5-minute
  expiry, 5 attempts, 30-second resend cooldown, older codes retired on reissue
- Google Sign-In with server-side ID-token verification, `sub`-keyed accounts,
  linking to an existing password or phone account, and profile refresh on each
  login
- Progressive profile completion: `needs_account_type` and
  `needs_contact_details` tell the app what to ask for
- Verified email and phone changes, staged so an unproven value never becomes
  the one you log in with
- Uniqueness enforced on email, phone, Google id and Aadhaar, each with a
  readable 409 rather than a 500

**Roles and scope**

- Three roles, with the principal as the school's administrator
- One module owning every scope decision, and a `None`-means-school-wide shape
  that makes "forgot to narrow" hard to write
- 404-not-403 everywhere, so endpoints cannot be walked for ids
- Co-teaching: a teacher's classes are the ones they own **plus** the ones they
  were added to, unioned in exactly one place

**Classes**

- Create, rename, recolour, delete, with case-insensitive per-teacher
  uniqueness including the unassigned pseudo-owner
- Unassigned classes as a first-class state
- Restore a class and its pupils from an archived class file in one
  transaction, keeping the original `ST_` ids and advancing the counter past
  them
- Set the whole teaching set, or name the class teacher
- The roster view: class, roll number, pupil name, in registration order

**Pupils**

- Registration with the full parent and guardian block
- The duplicate-child rule, enforced by a unique expression index and checked
  in SQL with matching `lower()` on both sides so Python and the database
  cannot disagree
- Full-record edits, with mobile changes notifying linked parent accounts
- Removal, taking attendance and guardian links with it
- Derived roll numbers that renumber on departure and never drift

**Attendance**

- Whole-class, single-day marking in one request, present or absent
- Re-marking as an update, with the correcting teacher recorded
- Pupils from other classes refused
- Reads by class or pupil, optionally by date, scoped per role
- Per-pupil summary with a null percentage when there is nothing recorded

**Subjects**

- School-wide, case-insensitively unique
- The two-way check: a principal's subject is approved at once, a teacher's
  proposal waits, and a pending name blocks a second proposal
- Approve (idempotent) and delete
- Assignment to teachers, approved subjects only

**Teacher records**

- Full profile, with partial completion reported rather than refused
- Aadhaar stored uniquely and returned as last four digits only
- Work experience as its own list, with fractional years
- Subject assignment, classes, and account details joined from `users`

**Approvals and notifications**

- Three request kinds raised by teachers, with payloads re-validated at
  approval time through the same code the direct path uses
- Duplicate-ask and double-answer both refused
- The principal's queue and a teacher's "my requests" list from one route
- Notifications with date, time, source, audience and stored message text
- Per-recipient read state, mark-one and mark-all, broadcast correctly refused
- Badge numbers: unread count for everyone, queue depth for the principal only

**Parent access**

- Automatic mapping by verified contact, from both directions
- Staff-made links by email or phone, never removed automatically
- Parents scoped to their own children for classes, pupils and attendance, and
  excluded from the roster, the guardian list and the approval queue

**Infrastructure**

- Alembic-owned schema, nine revisions, each with its reasoning and a
  `downgrade`
- Startup refuses a stale schema instead of migrating itself, so two workers
  cannot race through the same DDL
- Startup refuses to run with `OTP_DEBUG_RETURN` on outside development
- Race-safe readable ids from a counter table
- Validation errors collapsed into one sentence the app can show
- Tests run the real migrations against SQLite, so there is no second
  definition of the schema to drift

---

## 10. Migrations

```mermaid
graph LR
    A["0001 baseline<br/>schema as of 2026-09-17<br/>+ class_roster view<br/>+ seeded id_counters"]
    B["0002<br/>role = principal<br/>allowed by CHECK"]
    C["0003<br/>subjects + attendance<br/>+ the S counter row"]
    D["0004<br/>teacher profile<br/>teacher_subjects<br/>teacher_experience"]
    E["0005<br/>student_guardians"]
    F["0006<br/>nullable class owner<br/>class_teachers<br/>change_requests<br/>notifications"]
    G["0007<br/>contact_change_codes"]
    H["0008<br/>rename to student_mapping<br/>+ source, is_email_verified<br/>backfills verified phones"]
    I["0009 (head)<br/>normalise every phone to +91<br/>roll numbers in registration order"]

    A --> B --> C --> D --> E --> F --> G --> H --> I
```

Three things about this chain are worth a reviewer's time:

- **`0001` is a baseline, not a change.** The existing database was *stamped*
  with it rather than run through it. It also inlines the `class_roster` view
  SQL as a **copy** of the live definition, not an import: a migration has to
  keep doing what it did the day it was written, and importing a live constant
  would let an edit silently rewrite history. `0009` applies the same rule to
  `normalize_phone`.
- **Most of these are hand-written, because `--autogenerate` cannot see
  several things here**: expression indexes on `lower(...)` (unreflectable on
  SQLite), CHECK constraints (never compared), and views. `0004` is the
  cautionary tale — autogenerate produced a `NOT NULL` column with no default
  against a table that already had rows, which PostgreSQL would have refused
  outright, and an unnamed unique constraint whose downgrade had nothing to
  look up.
- **Backfills are deliberate and minimal.** `0008` maps existing
  verified-phone parents so they see their children without waiting for a
  sign-in; `0009` rewrites stored numbers. `0005` backfills **nothing**,
  because there is no safe guess about which account belongs to which child —
  that is exactly the judgement the school has to make, and a wrong one hands a
  stranger a child's records.

`app/migrations.py` is the Python face of this: `require_current()` at startup
raises `MigrationsOutOfDate` with the exact command to run, and the test suite
calls `upgrade_to_head()` against in-memory SQLite so every run exercises the
real migrations.

---

## 11. Configuration

| Setting                       | Default                    | Notes                                                                     |
| ----------------------------- | -------------------------- | ------------------------------------------------------------------------- |
| `ENVIRONMENT`                 | `development`              | Anything else is treated as real and tightens the checks below            |
| `SECRET_KEY`                  | `""`                       | Empty means a throwaway key per restart. **Must be set to deploy**        |
| `ALGORITHM`                   | `HS256`                    |                                                                           |
| `ACCESS_TOKEN_EXPIRE_MINUTES` | `10080` (7 days)           | No refresh tokens                                                         |
| `DATABASE_URL`                | `sqlite:///./growbuddy.db` | **PostgreSQL 18 in use**; the default is a leftover                       |
| `OTP_DEBUG_RETURN`            | `true`                     | Returns the code in the response. Startup fails if on outside development |
| `OTP_EXPIRE_MINUTES`          | `5`                        | Shared by OTP and contact-change codes                                    |
| `OTP_MAX_ATTEMPTS`            | `5`                        | Shared likewise                                                           |
| `OTP_LENGTH`                  | `6`                        |                                                                           |
| `GOOGLE_CLIENT_IDS`           | `""`                       | Comma-separated; a token is trusted only if its `aud` matches one         |

CORS is `allow_origins=["*"]`, which is honest for a Flutter app on a LAN plus
the Swagger page and must be narrowed before public exposure.

---

## 12. Testing

14 modules under `backend/tests/`, one per feature area: `test_auth`,
`test_google_auth`, `test_principal_role`, `test_principal_scope`,
`test_classes`, `test_class_teachers`, `test_student_edit`,
`test_student_mapping`, `test_student_portal`, `test_subjects`,
`test_attendance`, `test_teacher_profile`, `test_approvals`,
`test_contact_change`. Last recorded green at **270 tests on 2026-09-27**
(`docs/PROJECT.md`).

Tests run against in-memory SQLite, brought up by **the real Alembic
migrations** rather than `create_all` — so there is no second definition of the
schema that could drift from the one production runs. That choice is also why
`school.py` deletes child rows explicitly instead of trusting
`ON DELETE CASCADE` (§3.5).

The Flutter suite is a separate matter and is currently red; see
`docs/PROJECT.md`. It is not this blueprint's subject.

---

## 13. Open questions and known gaps

Listed plainly, because a review is worth more than a clean-looking document.

**Not wired up**

1. **No SMS or email delivery.** Both `request_otp` and
   `request_contact_change` log the code and return it when
   `OTP_DEBUG_RETURN` is on. The `TODO`s name MSG91 / Twilio and SES / SMTP.
   Everything else about those flows is finished; this is the one missing
   piece, and it is what `check_safe_for_environment` guards.
2. **Password reset has no backend at all.** The `password_reset_codes` table
   and model exist, with a two-timestamp design for the two-step flow — and
   **no endpoint, service or caller touches them**. The app has three screens
   that navigate between each other and talk to nothing.
3. **`notify_broadcast()` has no caller.** The audience column, the CHECK and
   the read-state refusal all exist and are tested; nothing raises a broadcast
   yet.
4. **`REQUEST_STUDENT_ADD` can be approved but can no longer be raised.**
   `approvals.approve()` still handles the kind, and `student_add_summary()` is
   still defined, but no route calls either since registration became direct on
   2026-09-27. Intentional (old requests must stay answerable), and worth a
   decision about when to retire it.

**Deployment-blocking**
5. **`SECRET_KEY` defaults to empty**, so tokens die on every restart.
6. **CORS is `*`**.
7. **`DATABASE_URL` defaults to SQLite** while the real database is
   PostgreSQL 18 — the default is misleading in a fresh `.env`.
8. **No rate limiting on `/auth/login`.** OTP requests have a 30-second
   cooldown and codes have attempt limits, but password login has neither.
9. **No refresh tokens and no revocation.** A 7-day token stays valid until it
   expires; deactivating an account is the only way to cut access off, and it
   works only because the dependency re-reads the user row on every request.

**Worth a second opinion**
10. **Aadhaar is stored at all.** It is unique, never returned in full, and
    excluded from the profile-completeness nag — but UIDAI's rules restrict
    both storing and displaying it, and "do we need this field" is a fair
    question to ask before the first real deployment.
11. **`students.photo_path` holds a path on the device that picked the photo**,
    which will not resolve on any other device. It waits on a decision about
    where images live.
12. **The duplicate-child rule is wide.** Ten columns including both parents'
    contacts. It is deliberately built so twins are two pupils, but a family
    that registers a second child with the same details and a typo'd name
    slips through, while re-registering a pupil after correcting a parent's
    email does not read as a duplicate.
13. **`class_roster.teacher_id` is the owner only** and is no longer a valid
    scope. One stale query against it would silently hide every co-taught
    class's pupils; worth grepging for.
14. **Attendance has two states**, `P` and `A`. The column is a one-character
    string rather than a boolean specifically so a third state is a CHECK
    change — but "late" does not exist yet.

**Not built yet** (from `docs/PROJECT.md`): events, the six class features,
grades, messages and the diary.
