import { useCallback, useEffect, useRef, useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import {
  getPapeLemiVisitorLocation,
  searchPapeLemiMunicipalityOptions,
} from "@/lib/brazilian-municipalities.functions";
import {
  normalizeMunicipalityText,
  parseMunicipalityQuery,
  type BrazilianMunicipality,
} from "@/lib/brazilian-municipalities";

type Selection = { id: number | null; city: string; state: string };
type Props = {
  city: string;
  state: string;
  municipalityIbgeId: number | null;
  onChange: (value: Selection | null) => void;
};

export function DeliveryMunicipalityField({ city, state, municipalityIbgeId, onChange }: Props) {
  const getVisitorLocation = useServerFn(getPapeLemiVisitorLocation);
  const searchMunicipalities = useServerFn(searchPapeLemiMunicipalityOptions);
  const [query, setQuery] = useState(city && state ? `${city}/${state}` : "");
  const [suggestions, setSuggestions] = useState<BrazilianMunicipality[]>([]);
  const [searching, setSearching] = useState(false);
  const [lookupFailed, setLookupFailed] = useState(false);
  const edited = useRef(false);
  const requestId = useRef(0);
  const onChangeRef = useRef(onChange);
  const visitorRef = useRef(getVisitorLocation);
  const searchRef = useRef(searchMunicipalities);
  onChangeRef.current = onChange;
  visitorRef.current = getVisitorLocation;
  searchRef.current = searchMunicipalities;

  useEffect(() => {
    if (city && state) return;
    let active = true;
    void visitorRef.current().then((location) => {
      if (!active || edited.current || !location) return;
      setQuery(`${location.city}/${location.state}`);
      onChangeRef.current(location);
    }).catch(() => undefined);
    return () => { active = false; };
  }, [city, state]);

  const selectMunicipality = useCallback((item: BrazilianMunicipality) => {
    edited.current = false;
    setQuery(`${item.city}/${item.state}`);
    setSuggestions([]);
    setLookupFailed(false);
    onChangeRef.current(item);
  }, []);

  useEffect(() => {
    if (!edited.current || query.trim().length < 2) {
      setSuggestions([]);
      setSearching(false);
      return;
    }
    const currentRequest = ++requestId.current;
    let active = true;
    const timer = window.setTimeout(() => {
      setSearching(true);
      void searchRef.current({ data: { query: query.trim() } }).then((matches) => {
        if (!active || currentRequest !== requestId.current) return;
        setSuggestions(matches);
        setSearching(false);
        setLookupFailed(false);
        const parsed = parseMunicipalityQuery(query);
        const exact = matches.filter((item) =>
          normalizeMunicipalityText(item.city) === normalizeMunicipalityText(parsed.city) &&
          (!parsed.state || item.state === parsed.state),
        );
        if (exact.length === 1) selectMunicipality(exact[0]);
      }).catch(() => {
        if (active && currentRequest === requestId.current) {
          setSuggestions([]);
          setSearching(false);
          setLookupFailed(true);
        }
      });
    }, 220);
    return () => { active = false; window.clearTimeout(timer); };
  }, [query, selectMunicipality]);

  function edit(value: string) {
    edited.current = true;
    setQuery(value);
    setSuggestions([]);
    setLookupFailed(false);
    const parsed = parseMunicipalityQuery(value);
    if (parsed.state && parsed.city.length >= 2) {
      onChangeRef.current({ id: null, city: parsed.city, state: parsed.state });
    } else {
      onChangeRef.current(null);
    }
  }

  return (
    <div className="grid min-w-0 gap-1.5 text-xs font-medium sm:col-span-2">
      <label htmlFor="delivery-city-uf">Cidade e UF para entrega *</label>
      <input
        id="delivery-city-uf"
        value={query}
        onChange={(event) => edit(event.target.value)}
        maxLength={120}
        autoComplete="address-level2"
        autoCapitalize="words"
        spellCheck={false}
        role="combobox"
        aria-autocomplete="list"
        aria-expanded={suggestions.length > 0}
        aria-controls="delivery-city-uf-options"
        placeholder="Ex.: Curitiba/PR"
        className="w-full border border-input bg-background px-3 py-3 text-base outline-none transition-colors focus:border-primary md:text-sm"
      />
      {searching && <p role="status" className="text-xs text-muted-foreground">Consultando municípios…</p>}
      {!searching && query.trim().length >= 2 && !municipalityIbgeId && suggestions.length === 0 && (
        <p role="status" className="text-xs text-muted-foreground">
          {lookupFailed ? "Catálogo temporariamente indisponível. Tente novamente." : "Não encontramos essa combinação. Confira a cidade e a UF."}
        </p>
      )}
      {suggestions.length > 0 && (
        <ul id="delivery-city-uf-options" role="listbox" className="max-h-44 overflow-y-auto border border-border bg-background p-1">
          {suggestions.map((item) => (
            <li key={item.id}>
              <button
                type="button"
                role="option"
                aria-selected={false}
                onMouseDown={(event) => event.preventDefault()}
                onClick={() => selectMunicipality(item)}
                className="min-h-11 w-full px-3 py-2 text-left text-sm hover:bg-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
              >
                {item.city}/{item.state}
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
