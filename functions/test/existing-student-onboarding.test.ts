import {describe, expect, it} from "vitest";

import {
  buildPendingOnboardingData,
  canonicalStudentLevel,
  conflictMessage,
  namesMatch,
  normalizeStudentContact,
  parseExistingStudentOnboardingRequest,
  studentContactLookupValues,
} from "../src/existing-student-onboarding.js";

describe("existing-student onboarding", () => {
  it("normalizes the public request without accepting extra subject copies", () => {
    expect(parseExistingStudentOnboardingRequest({
      studentName: "  Alicia Tan ",
      studentContactNo: " 81234567 ",
      classes: ["math", "math", "physics"],
    })).toEqual({
      studentName: "Alicia Tan",
      studentContactNo: "81234567",
      classes: ["math", "physics"],
      studentLevel: null,
    });
  });

  it("matches names case-insensitively but still requires both identity fields", () => {
    expect(namesMatch("Alicia Tan", " alicia tan ")).toBe(true);
    expect(namesMatch("Alicia Tan", "Alicia Lim")).toBe(false);
  });

  it("matches legacy spreadsheet phone formats without requiring users to type .0", () => {
    expect(normalizeStudentContact("88763359.0")).toBe("88763359");
    expect(normalizeStudentContact("+65 8876 3359")).toBe("88763359");
    expect(studentContactLookupValues("88763359")).toContain("88763359.0");
  });

  it("builds the standard pending-onboarding shape from the stored profile", () => {
    expect(buildPendingOnboardingData({
      role: "student",
      name: " Alicia Tan ",
      studentContactNo: " 81234567 ",
      parentName: "Grace Tan",
      parentContactNo: "98765432",
      email: "billing@example.com",
      address: "1 Test Street",
      postalCode: "123456",
      school: "Axis Secondary",
      subjectCombi: "PCME",
      level: "JC1",
      referralCode: " FRIEND-42 ",
    }, ["physics"], "JC1")).toEqual({
      studentName: "Alicia Tan",
      studentContactNo: "81234567",
      parentName: "Grace Tan",
      parentContactNo: "98765432",
      email: "billing@example.com",
      address: "1 Test Street",
      postalCode: "123456",
      school: "Axis Secondary",
      subjectCombi: "PCME",
      level: "JC1",
      referralCode: "FRIEND-42",
      classes: ["physics"],
    });
  });

  it("accepts a supplied level for a legacy student while normalizing aliases", () => {
    expect(canonicalStudentLevel(" sec 3 ")).toBe("Secondary 3");
    expect(canonicalStudentLevel("J2")).toBe("JC2");
    expect(canonicalStudentLevel("unknown")).toBeNull();
    expect(parseExistingStudentOnboardingRequest({
      studentName: "Alicia Tan",
      studentContactNo: "81234567",
      studentLevel: "IB6",
      classes: ["physics"],
    }).studentLevel).toBe("IB6");
  });

  it("explains only the selected subjects that are already active", () => {
    expect(conflictMessage(["HL Mathematics", "Physics"]))
      .toBe(
        "The student is already taking the selected subjects: " +
        "HL Mathematics, Physics. Remove them and try again.",
      );
  });
});
