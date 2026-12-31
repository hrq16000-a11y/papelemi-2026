import { useCallback, useEffect, useRef, useState, type KeyboardEvent } from "react";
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

const optionId = (id: number) => `delivery-city-uf-option-${id}`;

export function DeliveryMunicipalityField({ city, state, municipalityIbgeId, onChange }: Props) {
  const getVisitorLocation = useServerFn(getPapeLemiVisitorLocation);
  const searchMunicipalities = useServerFn(searchPapeLemiMunicipalityOptions);
  const [query, setQuery] = useState(city && state ? `${city}/${state}` : "");
  const [suggestions, setSuggestions] = useState<BrazilianMunicipality[]>([]);
  const [searching, setSearching] = useState(false);
  const [lookupFailed, setLookupFailed] = useState(false);
  const [activeIndex, setActiveIndex] = useState(-1);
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
    setActiveIndex(-1);
    setLookupFailed(false);
    onChangeRef.current(item);
  }, []);

  useEffect(() => {
    if (!edited.current || query.trim().length < 2) {
      setSuggestions([]);
      setSearching(false);
      setActiveIndex(-1);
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
        setActiveIndex(-1);

        const parsed = parseMunicipalityQuery(query);
        const normalizedCity = normalizeMunicipalityText(parsed.city);
        const exact = matches.filter((item) =>
          normalizeMunicipalityText(item.city) === normalizedCity &&
          (!parsed.state || item.state === parsed.state),
        );
        const hasLongerPrefix = matches.some((item) => {
          const candidate = normalizeMunicipalityText(item.city);
          return candidate.startsWith(normalizedCity) && candidate !== normalizedCity;
        });

        // A city-only prefix is not a completed choice if a longer municipality
        // shares it. An explicit city/UF pair can be accepted when unique.
        const uniqueMatch = exact.length === 1 ? exact[0] : undefined;
        if (uniqueMatch && (parsed.state !== null || !hasLongerPrefix)) {
          selectMunicipality(uniqueMatch);
        }
      }).catch(() => {
        if (active && currentRequest === requestId.current) {
          setSuggestions([]);
          setSearching(false);
          setLookupFailed(true);
          setActiveIndex(-1);
        }
      });
    }, 220);
    return () => { active = false; window.clearTimeout(timer); };
  }, [query, selectMunicipality]);

  function edit(value: string) {
    edited.current = true;
    setQuery(value);
    setSuggestions([]);
    setActiveIndex(-1);
    setLookupFailed(false);
    const parsed = parseMunicipalityQuery(value);
    if (parsed.state && parsed.city.length >= 2) {
      onChangeRef.current({ id: null, city: parsed.city, state: parsed.state });
    } else {
      onChangeRef.current(null);
    }
  }

  function handleKeyDown(event: KeyboardEvent<HTMLInputElement>) {
    if (event.key === "Escape" && suggestions.length > 0) {
      event.preventDefault();
      setSuggestions([]);
      setActiveIndex(-1);
      return;
    }
    if (suggestions.length === 0) return;
    if (event.key === "ArrowDown") {
      event.preventDefault();
      setActiveIndex((current) => current < 0 ? 0 : (current + 1) % suggestions.length);
    } else if (event.key === "ArrowUp") {
      event.preventDefault();
      setActiveIndex((current) => current < 0 ? suggestions.length - 1 : (current - 1 + suggestions.length) % suggestions.length);
    } else if (event.key === "Enter" && activeIndex >= 0) {
      const selected = suggestions[activeIndex];
      if (selected) {
        event.preventDefault();
        selectMunicipality(selected);
      }
    }
  }

  const activeSuggestion = activeIndex >= 0 ? suggestions[activeIndex] : undefined;

  return (
    <div className="grid min-w-0 gap-1.5 text-xs font-medium sm:col-span-2">
      <label htmlFor="delivery-city-uf">Cidade e UF para entrega *</label>
      <input
        id="delivery-city-uf"
        value={query}
        onChange={(event) => edit(event.target.value)}
        onKeyDown={handleKeyDown}
        maxLength={120}
        autoComplete="address-level2"
        autoCapitalize="words"
        spellCheck={false}
        role="combobox"
        aria-autocomplete="list"
        aria-expanded={suggestions.length > 0}
        aria-controls="delivery-city-uf-options"
        aria-activedescendant={activeSuggestion ? optionId(activeSuggestion.id) : undefined}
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
          {suggestions.map((item, index) => (
            <li key={item.id} role="presentation">
              <button
                id={optionId(item.id)}
                type="button"
                role="option"
                aria-selected={activeIndex === index}
                onMouseDown={(event) => event.preventDefault()}
                onMouseEnter={() => setActiveIndex(index)}
                onClick={() => selectMunicipality(item)}
                className={`min-h-11 w-full px-3 py-2 text-left text-sm hover:bg-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring ${activeIndex === index ? "bg-muted" : ""}`}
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
