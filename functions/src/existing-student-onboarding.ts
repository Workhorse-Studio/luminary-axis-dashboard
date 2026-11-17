import {getFirestore, type DocumentData, type QueryDocumentSnapshot} from "firebase-admin/firestore";
import * as logger from "firebase-functions/logger";
import {HttpsError, onCall} from "firebase-functions/v2/https";

const maximumSubjectCount = 10;

export interface ExistingStudentOnboardingRequest {
  studentName: string;
  studentContactNo: string;
  classes: string[];
  studentLevel: string | null;
}

export type ExistingStudentOnboardingResponse =
  | {status: "done"}
  | {status: "error"; message: string};

function requiredTrimmedString(
  value: unknown,
  field: string,
  maximumLength: number,
): string {
  if (typeof value !== "string" || value.trim() === "") {
    throw new HttpsError("invalid-argument", `Enter the student's ${field}.`);
  }
  const normalized = value.trim();
  if (normalized.length > maximumLength) {
    throw new HttpsError("invalid-argument", `The student's ${field} is too long.`);
  }
  return normalized;
}

const studentLevels = new Map<string, string>([
  ["SECONDARY 1", "Secondary 1"],
  ["SEC 1", "Secondary 1"],
  ["S1", "Secondary 1"],
  ["SECONDARY 2", "Secondary 2"],
  ["SEC 2", "Secondary 2"],
  ["S2", "Secondary 2"],
  ["SECONDARY 3", "Secondary 3"],
  ["SEC 3", "Secondary 3"],
  ["S3", "Secondary 3"],
  ["SECONDARY 4", "Secondary 4"],
  ["SEC 4", "Secondary 4"],
  ["S4", "Secondary 4"],
  ["SECONDARY 5", "Secondary 5"],
  ["SEC 5", "Secondary 5"],
  ["S5", "Secondary 5"],
  ["JC1", "JC1"],
  ["J1", "JC1"],
  ["JC2", "JC2"],
  ["J2", "JC2"],
  ["IB5", "IB5"],
  ["IB6", "IB6"],
]);

export function canonicalStudentLevel(value: unknown): string | null {
  if (typeof value !== "string") return null;
  return studentLevels.get(value.trim().toUpperCase()) ?? null;
}

export function parseExistingStudentOnboardingRequest(
  data: unknown,
): ExistingStudentOnboardingRequest {
  if (!data || typeof data !== "object") {
    throw new HttpsError("invalid-argument", "Invalid onboarding request.");
  }
  const payload = data as Record<string, unknown>;
  const studentName = requiredTrimmedString(payload.studentName, "full name", 200);
  const studentContactNo = requiredTrimmedString(
    payload.studentContactNo,
    "contact number",
    50,
  );
  const rawStudentLevel = payload.studentLevel;
  if (rawStudentLevel != null && canonicalStudentLevel(rawStudentLevel) == null) {
    throw new HttpsError("invalid-argument", "Select a valid student level.");
  }
  if (!Array.isArray(payload.classes) || payload.classes.length === 0) {
    throw new HttpsError("invalid-argument", "Select at least one subject.");
  }
  if (payload.classes.length > maximumSubjectCount) {
    throw new HttpsError(
      "invalid-argument",
      `Select no more than ${maximumSubjectCount} subjects.`,
    );
  }
  const classes = [...new Set(payload.classes.map((value) => {
    if (typeof value !== "string" || value.trim() === "" || value.length > 128) {
      throw new HttpsError("invalid-argument", "Invalid subject selection.");
    }
    return value.trim();
  }))];
  return {
    studentName,
    studentContactNo,
    classes,
    studentLevel: canonicalStudentLevel(rawStudentLevel),
  };
}

export function namesMatch(left: string, right: unknown): boolean {
  return typeof right === "string" &&
    left.trim().toLocaleLowerCase("en-SG") === right.trim().toLocaleLowerCase("en-SG");
}

export function normalizeStudentContact(value: unknown): string {
  if (typeof value !== "string" && typeof value !== "number") return "";
  const withoutSpreadsheetDecimal = String(value).trim().replace(/\.0+$/, "");
  const digits = withoutSpreadsheetDecimal.replace(/\D/g, "");
  return digits.length === 10 && digits.startsWith("65")
    ? digits.slice(2)
    : digits;
}

export function studentContactLookupValues(value: string): string[] {
  const normalized = normalizeStudentContact(value);
  return [...new Set([
    value.trim(),
    normalized,
    `${normalized}.0`,
    `65${normalized}`,
    `+65${normalized}`,
  ].filter((candidate) => candidate !== ""))];
}

function validStudentProfile(data: DocumentData): boolean {
  const requiredStrings = [
    "name",
    "studentContactNo",
    "parentName",
    "parentContactNo",
    "email",
    "address",
    "postalCode",
    "school",
    "subjectCombi",
  ];
  return requiredStrings.every((key) =>
    typeof data[key] === "string" && (data[key] as string).trim() !== ""
  );
}

export function buildPendingOnboardingData(
  student: DocumentData,
  classes: string[],
  level: string,
): DocumentData {
  if (!validStudentProfile(student)) {
    throw new Error("Matched student profile is incomplete.");
  }
  return {
    studentName: (student.name as string).trim(),
    studentContactNo: (student.studentContactNo as string).trim(),
    parentName: (student.parentName as string).trim(),
    parentContactNo: (student.parentContactNo as string).trim(),
    email: (student.email as string).trim(),
    address: (student.address as string).trim(),
    postalCode: (student.postalCode as string).trim(),
    school: (student.school as string).trim(),
    subjectCombi: (student.subjectCombi as string).trim(),
    level,
    referralCode: typeof student.referralCode === "string"
      ? student.referralCode.trim() || null
      : null,
    classes,
  };
}

export function conflictMessage(subjectNames: string[]): string {
  const label = subjectNames.length === 1 ? "subject" : "subjects";
  return `The student is already taking the selected ${label}: ${subjectNames.join(", ")}. ` +
    `Remove ${subjectNames.length === 1 ? "it" : "them"} and try again.`;
}

async function activeTemplateIdsForStudent(
  student: QueryDocumentSnapshot<DocumentData>,
): Promise<Set<string>> {
  const database = getFirestore();
  // Class rosters, less withdrawals, are the record of enrolment.
  const rosterSnapshot = await database.collection("classes")
    .where("students", "array-contains", student.id)
    .get();
  const activeClassIds = new Set<string>();
  const withdrawn = student.data().withdrawn;
  for (const classDocument of rosterSnapshot.docs) {
    if (!withdrawn || typeof withdrawn !== "object" || withdrawn[classDocument.id] !== true) {
      activeClassIds.add(classDocument.id);
    }
  }
  if (activeClassIds.size === 0) return new Set<string>();

  const classDocuments = await database.getAll(
    ...[...activeClassIds].map((id) => database.collection("classes").doc(id)),
  );
  return new Set(classDocuments.flatMap((document) => {
    const templateReference = document.data()?.templateReference;
    return typeof templateReference === "string" ? [templateReference] : [];
  }));
}

export async function processExistingStudentOnboarding(
  requestData: unknown,
): Promise<ExistingStudentOnboardingResponse> {
  const request = parseExistingStudentOnboardingRequest(requestData);
  const database = getFirestore();
  const candidates = await database.collection("users")
    .where("studentContactNo", "in", studentContactLookupValues(request.studentContactNo))
    .limit(30)
    .get();
  const student = candidates.docs.find((candidate) => {
    const data = candidate.data();
    return data.role === "student" &&
      normalizeStudentContact(data.studentContactNo) ===
        normalizeStudentContact(request.studentContactNo) &&
      namesMatch(request.studentName, data.name);
  });

  // Deliberately return the same response as a successful submission. Never
  // disclose whether the supplied identity details matched a student.
  if (!student) return {status: "done"};

  // Student documents created before the level field was introduced remain
  // valid profiles. Ask for the level only for those legacy records instead
  // of failing the whole subject-addition workflow with an internal error.
  const storedLevel = canonicalStudentLevel(student.data().level);
  const level = storedLevel ?? request.studentLevel;
  if (level == null) {
    return {
      status: "error",
      message: "Select the student's level to complete this legacy profile.",
    };
  }

  const templateDocuments = await database.getAll(
    ...request.classes.map((id) => database.collection("templates").doc(id)),
  );
  if (templateDocuments.some((document) => !document.exists)) {
    return {
      status: "error",
      message: "One or more selected subjects are no longer available. Refresh and try again.",
    };
  }

  const activeTemplateIds = await activeTemplateIdsForStudent(student);
  const conflicts = templateDocuments.filter((document) => activeTemplateIds.has(document.id));
  if (conflicts.length > 0) {
    const subjectNames = conflicts.map((document) => {
      const className = document.data()?.className;
      return typeof className === "string" ? className : "Unknown subject";
    });
    return {status: "error", message: conflictMessage(subjectNames)};
  }

  const pendingReference = database.collection("global").doc("state")
    .collection("pendingOnboarding")
    .doc();
  const batch = database.batch();
  if (storedLevel == null) {
    batch.update(student.ref, {level});
  }
  batch.set(
    pendingReference,
    buildPendingOnboardingData(student.data(), request.classes, level),
  );
  await batch.commit();
  return {status: "done"};
}

export function createExistingStudentOnboardingFunction() {
  return onCall(
    async (request): Promise<ExistingStudentOnboardingResponse> => {
      try {
        return await processExistingStudentOnboarding(request.data);
      } catch (error) {
        if (error instanceof HttpsError) throw error;
        logger.error("Existing-student onboarding failed", {error});
        throw new HttpsError("internal", "Unable to process the onboarding request.");
      }
    },
  );
}
