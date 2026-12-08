/*
 * YEMZY PAY
 * Supabase Client Configuration
 *
 * This file prepares the shared Supabase client
 * for use across the application.
 *
 * IMPORTANT:
 * Add your actual Supabase project URL and
 * publishable (anon) key when the project is configured.
 *
 * NEVER place a Supabase service-role key here.
 */

const SUPABASE_URL = "";

const SUPABASE_ANON_KEY = "";


/*
 * Supabase client
 *
 * The client will be initialized after the
 * Supabase project credentials are provided.
 */

let supabaseClient = null;


/*
 * Initialize Supabase
 *
 * This function checks whether the required
 * configuration is available before connecting.
 */

function initializeSupabase() {
    if (!SUPABASE_URL || !SUPABASE_ANON_KEY) {
        console.warn(
            "YEMZY PAY: Supabase configuration is not available yet."
        );

        return null;
    }

    if (typeof window.supabase === "undefined") {
        console.error(
            "YEMZY PAY: Supabase library has not been loaded."
        );

        return null;
    }

    if (!supabaseClient) {
        supabaseClient = window.supabase.createClient(
            SUPABASE_URL,
            SUPABASE_ANON_KEY
        );
    }

    return supabaseClient;
}


/*
 * Get the initialized Supabase client
 */

function getSupabaseClient() {
    if (!supabaseClient) {
        return initializeSupabase();
    }

    return supabaseClient;
    }
