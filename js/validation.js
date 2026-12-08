
/*
 * YEMZY PAY
 * Form Validation Utilities
 *
 * This file contains reusable validation functions
 * for checking user input across the application.
 */

(function () {
    "use strict";


    // Check whether a value is empty
    function isRequired(value) {
        return (
            value !== null &&
            value !== undefined &&
            String(value).trim() !== ""
        );
    }


    // Check whether an email address has a valid basic format
    function isValidEmail(email) {
        if (!isRequired(email)) {
            return false;
        }

        const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

        return emailPattern.test(String(email).trim());
    }


    // Check whether a password meets the minimum length
    function isValidPassword(password) {
        return (
            typeof password === "string" &&
            password.length >= 8
        );
    }


    // Check whether a Nigerian mobile number has an accepted format
    function isValidNigerianPhone(phone) {
        if (!isRequired(phone)) {
            return false;
        }

        const cleanedPhone = String(phone).replace(/[\s()-]/g, "");

        const phonePattern = /^(?:0[789][01]\d{8}|\+?234[789][01]\d{8})$/;

        return phonePattern.test(cleanedPhone);
    }


    // Make validation functions available to other application scripts
    window.YEMZYValidation = Object.freeze({
        isRequired,
        isValidEmail,
        isValidPassword,
        isValidNigerianPhone
    });

})();
