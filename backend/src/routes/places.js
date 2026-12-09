import { Router } from 'express';
import { ah, num, HttpError } from '../util.js';
import { nearbyPlaces, reverseGeocode, attribution } from '../places.js';

const r = Router();
const point = (q) => ({ lat: num(q.lat, { min: -90, max: 90, name: 'lat' }), lng: num(q.lng, { min: -180, max: 180, name: 'lng' }) });

/** Named establishments near a GPS point (OpenStreetMap), nearest first. */
r.get('/places/nearby', ah(async (req, res) => {
  const { lat, lng } = point(req.query);
  try {
    const places = await nearbyPlaces(lat, lng, Number(req.query.radius) || 800);
    const google = places.some((p) => p.ref.startsWith('google:'));
    res.json({ places, source: google ? 'google' : 'osm', attribution: google ? 'Google Maps' : attribution });
  } catch (e) {
    console.error('nearby places:', e.message);
    throw new HttpError(503, 'Nearby places are unavailable right now – choose "Other" and type the establishment', 'places_unavailable');
  }
}));

/** Village / district for a GPS point (OpenStreetMap Nominatim). */
r.get('/places/reverse', ah(async (req, res) => {
  const { lat, lng } = point(req.query);
  try {
    res.json({ ...(await reverseGeocode(lat, lng)), attribution });
  } catch (e) {
    console.error('reverse geocode:', e.message);
    throw new HttpError(503, 'Address lookup is unavailable right now – type village and district', 'reverse_unavailable');
  }
}));

export default r;
