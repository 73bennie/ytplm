function clean(s) {
    s = tolower(s)
    
    # Transliteration
    gsub(/á|à|â|ä|ã|å/, "a", s); gsub(/é|è|ê|ë/, "e", s); gsub(/í|ì|î|ï/, "i", s)
    gsub(/ó|ò|ô|ö|õ|ø/, "o", s); gsub(/ú|ù|û|ü/, "u", s); gsub(/ñ/, "n", s); gsub(/ç/, "c", s)

    gsub(/&/, "and", s)
    gsub(/\.\.\./, "", s)                         
    gsub(/#[^[:space:]]+/, "", s)                 
    gsub(/[\000\047,!]/, "", s)                   
    gsub(/[^[:alpha:][:digit:][:punct:][:space:]]/, "", s) 
    gsub(/\//, "-", s)                            # Replace forward slash with hyphen
    gsub(/[\\\\:*?"<>|]/, " ", s)                 # Replace remaining bad chars with space
#    gsub(/[\/\\\\:*?"<>|]/, " ", s)               
    gsub(/[[:cntrl:]]/, "", s)                    
    
    # Spacing cleanup
    gsub(/[[:space:]]+/, " ", s)
    gsub(/\( /, "(", s); gsub(/ \)/, ")", s)
    sub(/^ /, "", s); sub(/ $/, "", s)
    
    return s ? s : "[unknown]"
}

function esc(s) { 
    gsub(/\047/, "''", s); return "\047" s "\047" 
}

{
    printf "INSERT OR REPLACE INTO tracks VALUES (%s, %s, %d, %s, %s, %s, %s, 0, 0, NULL);\n",
        esc($1), esc($2), $3, esc(clean($4)), esc(clean($5)), esc(clean($6)), esc($7)
}
