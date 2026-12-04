# Guest cinema catalog and image notices

The catalog contains 50 real films, 227 people and six editorial collections. It is a fixed, offline data source, not simulated website data. There are no bundled movies, fabricated community accounts, public ratings or reviews.

Names, years and film/person relationships were checked against [Wikidata](https://www.wikidata.org/), whose structured data is available under [CC0](https://www.wikidata.org/wiki/Wikidata:Licensing). Each film's `Q` identifier links to its source. Chinese introductions and collection descriptions were written for JNext and follow the project license.

The covers are posters or film stills from Wikimedia Commons. **They retain their individual licenses; the JNext custom license does not replace or restrict those licenses.** Public-domain status and license descriptions are those recorded on each linked source file page. They are not a claim that every film itself is public domain in every jurisdiction.

[provenance.json](provenance.json) records each cover's author/credit, source file page, license and license URL, modifications, dimensions, byte count and SHA-256. It is part of the source distribution. The corresponding credit, source and license are also included in `catalog.json` and accessible in each film's “资料与封面来源” section in the app.

All covers were resized while preserving their aspect ratio and encoded as WebP; the app may crop them to a cover frame. Any derivative of a CC BY-SA image remains under that image's stated CC BY-SA license. Preserve the attribution and license for each image when redistributing or modifying it. No endorsement by the artists or film creators is implied.

Only `catalog.json` and `posters/` are bundled at runtime. Collection illustrations reuse the same covers. There are no added fonts, remote catalog queries, analytics services or runtime dependencies.
