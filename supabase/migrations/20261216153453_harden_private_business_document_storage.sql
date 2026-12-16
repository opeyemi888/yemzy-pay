-- Harden private business/employee document uploads and permit authorised read-only document access.
-- Development only.

update storage.buckets
set public=false,
    file_size_limit=10485760,
    allowed_mime_types=array[
      'application/pdf',
      'image/jpeg',
      'image/png',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
    ]::text[]
where id='yemzy-business-documents';

alter policy yemzy_business_documents_select on storage.objects
using (
 bucket_id='yemzy-business-documents'
 and public.can_view_business_documents(public.storage_business_id_from_path(name))
);
