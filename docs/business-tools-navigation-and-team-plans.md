# YEMZY PAY Business Tools and Team Plan Access

This document records the Development navigation and entitlement model for the Business Tools centre.

## Team seats

The seat allowance includes the business owner. Active team members and unexpired pending invitations consume seats. Employee records do not consume team seats.

| Plan code | Additional seats | Total seats |
|---|---:|---:|
| free | 0 | 1 |
| starter | 2 | 3 |
| professional | 7 | 8 |
| business (Business/Enterprise) | 24 | 25 |

The current Business/Enterprise allowance is a hard 25-seat limit. Self-service paid seat add-ons are not implemented yet.

## Team permissions

- Protected standard roles remain available according to the existing team-management access rules.
- Custom role creation and the granular permission builder require the `team.custom_roles` entitlement.
- Advanced team permissions require the `team.advanced_permissions` entitlement.
- Backend role creation, assignment, invitation and acceptance functions re-check their entitlements. Hiding a control in the browser is not the security boundary.

## Business Tools navigation

The dashboard hamburger menu links to the Business Tools centre. Settings also links to the centre. The centre displays only workspaces allowed by the selected business plan and the signed-in member's permissions.

| Workspace | Route |
|---|---|
| Bulk Registration | `bulk-registration-workspace.html` |
| Import Approvals | `approvals.html` |
| Saved Import Error Reports | `bulk-import-reports.html` |
| Business Overview | `business-overview.html` |
| Payroll & Financial Reports | `payroll-reports.html` |
| Workforce Analytics | `workforce-analytics.html` |
| Team & Permissions | `settings.html#team-section` |
| Activity & Audit History | `activity-log.html` |
| Dedicated Account Support | `support.html` |

The spreadsheet workspace is intentionally limited to workbook creation, saved spreadsheets and import history. Approvals, analytics, audit history, saved error reports and support are separate workspaces to avoid mixing unrelated tasks into the spreadsheet picker.

## Environment boundary

All changes for this work are committed to `yemzy-development` and use the Development Supabase project. The `main` branch and Production Supabase project are not modified by this work.
